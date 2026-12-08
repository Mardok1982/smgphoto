import SwiftUI
import AppKit
import Combine
import CoreImage
import CoreImage.CIFilterBuiltins
import UniformTypeIdentifiers

/// Stato di un documento aperto (uno per finestra).
@MainActor
final class EditorDocument: ObservableObject, Identifiable {
    let id = UUID()

    // Contenuto
    @Published var canvasSize: CGSize = .zero { didSet { contentChanged() } }
    @Published var layers: [Layer] = [] { didSet { contentChanged() } }
    @Published var activeLayerID: UUID?
    @Published var selection: Selection?
    @Published var dpi: Double = 300
    @Published var fileURL: URL?
    @Published var untitledName = "Senza titolo"
    @Published var isDirty = false

    // Strumenti
    @Published var tool: Tool = .brush
    @Published var fgColor: RGBAColor = .black
    @Published var bgColor: RGBAColor = .white
    @Published var brushSize: Double = 40
    @Published var brushHardness: Double = 0.7
    @Published var brushOpacity: Double = 1
    @Published var selectionMode: SelectionMode = .replace
    @Published var feather: Double = 0
    @Published var cropRect: CGRect?
    // Secchiello e pennello maschera
    @Published var bucketTolerance: Double = 32
    @Published var bucketContiguous = true
    @Published var bucketAllLayers = false
    @Published var maskPaintReveal = false
    /// La maschera del livello attivo è selezionata: pennello e gomma dipingono sulla maschera.
    @Published var editingMask = false
    /// Mostra la maschera in bianco e nero al posto dell'immagine (⌥ clic sulla miniatura).
    var viewMaskID: UUID? { didSet { contentChanged() } }
    /// Anteprima della maschera durante il pennello maschera.
    var maskOverride: (id: UUID, image: CIImage)? { didSet { contentChanged() } }

    /// Impostazioni per la prossima forma disegnata.
    @Published var shapeDraft = ShapeProps()

    // Interfaccia
    @Published var activeSheet: SheetKind?
    @Published var sideTab: SideTab = .adjust
    @Published var busy: String?
    /// Se impostato, la finestra di attesa mostra il pulsante «Annulla».
    @Published var busyCancel: (() -> Void)?
    @Published var alertMessage: String?
    @Published var aiOutput = ""
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    let status = StatusInfo()
    let viewCommands = PassthroughSubject<ViewCommand, Never>()

    /// Anteprima del tratto di pennello in corso (sostituisce il contenuto del livello attivo).
    var strokeOverride: (id: UUID, image: CIImage)? { didSet { contentChanged() } }
    /// Anteprima della gabbia di trasformazione (contenuto del livello trasformato).
    var transformOverride: (id: UUID, image: CIImage)? { didSet { contentChanged() } }
    /// Livelli selezionati insieme a quello attivo (⌘ clic nel pannello Livelli).
    @Published var selectedLayerIDs: Set<UUID> = []
    @Published var transformActive = false
    @Published var transformMode: TransformMode = .free
    @Published var alignTarget: AlignTarget = .canvas
    var isInteracting = false
    /// Spostamenti in corso (strumento Sposta), applicati solo al rilascio del mouse.
    private(set) var movePreview: [UUID: CGPoint] = [:] { didSet { contentChanged() } }
    /// Livello di testo in modifica sulla tela (nascosto nel disegno: lo mostra il campo di testo).
    var editingTextLayerID: UUID? { didSet { contentChanged() } }
    var awaitingWebImage = false
    var webImportChangeCount = 0

    private(set) var contentVersion = 0
    private var compositeCache: (version: Int, preview: Bool, image: CGImage)?
    private var thumbCache: [UUID: (src: CGImage, thumb: CGImage)] = [:]
    private var maskThumbCache: [UUID: (src: CGImage, thumb: CGImage)] = [:]

    // MARK: Proprietà derivate

    var isEmpty: Bool { layers.isEmpty }
    var displayName: String { fileURL?.deletingPathExtension().lastPathComponent ?? untitledName }
    var canvasRect: CGRect { CGRect(origin: .zero, size: canvasSize) }
    var activeIndex: Int? { layers.firstIndex { $0.id == activeLayerID } }
    var activeLayer: Layer? { activeIndex.map { layers[$0] } }

    private func contentChanged() { contentVersion &+= 1 }

    func alert(_ m: String) { alertMessage = m }

    func requestFit() {
        Task { @MainActor in self.viewCommands.send(.fit) }
    }

    // MARK: Composizione

    /// Composizione del documento. `level` > 0 = anteprima ridotta (1/2^level) per lo schermo.
    func compositeCI(level: Int = 0) -> CIImage {
        var overrides: [UUID: CIImage] = [:]
        let k = Compositor.scale(level)
        for o in [strokeOverride, transformOverride].compactMap({ $0 }) {
            overrides[o.id] = level == 0 ? o.image : o.image.transformed(by: CGAffineTransform(scaleX: k, y: k))
        }
        if let vid = viewMaskID, let l = layers.first(where: { $0.id == vid }), l.mask != nil || maskOverride?.id == vid {
            // Vista della sola maschera (come ⌥ clic in Photoshop).
            let s = Compositor.scale(level)
            var m = (maskOverride?.id == vid ? maskOverride!.image : IU.maskCI(l.mask!))
            if level > 0 { m = m.transformed(by: CGAffineTransform(scaleX: s, y: s)) }
            let r = CGRect(x: 0, y: 0, width: canvasSize.width * s, height: canvasSize.height * s)
            return m.composited(over: CIImage(color: CIColor.black).cropped(to: r)).cropped(to: r)
        }
        if let tid = editingTextLayerID { overrides[tid] = CIImage.empty() }
        var list = layers
        if !movePreview.isEmpty {
            list = list.map { l in
                guard let d = movePreview[l.id] else { return l }
                var m = l
                m.offset = CGPoint(x: l.offset.x + d.x, y: l.offset.y + d.y)
                return m
            }
        }
        var maskOverrides: [UUID: CIImage] = [:]
        if let m = maskOverride {
            maskOverrides[m.id] = level == 0 ? m.image : m.image.transformed(by: CGAffineTransform(scaleX: k, y: k))
        }
        return Compositor.composite(list, canvas: canvasSize, overrides: overrides, maskOverrides: maskOverrides, level: level)
    }

    /// Immagine finale del documento. In "preview" è ridotta per restare fluida durante i trascinamenti.
    func compositeImage(preview: Bool) -> CGImage? {
        guard canvasSize.width >= 1, canvasSize.height >= 1 else { return nil }
        if let c = compositeCache, c.version == contentVersion, (c.preview == preview || !c.preview) {
            return c.image
        }
        var ci = compositeCI()
        var rect = canvasRect
        let maxDim = max(canvasSize.width, canvasSize.height)
        let usePreview = preview && maxDim > 2000
        if usePreview {
            let s = 2000 / maxDim
            ci = ci.transformed(by: CGAffineTransform(scaleX: s, y: s))
            rect = CGRect(x: 0, y: 0, width: ceil(canvasSize.width * s), height: ceil(canvasSize.height * s))
        }
        guard let img = IU.render(ci, rect: rect) else { return nil }
        compositeCache = (contentVersion, usePreview, img)
        return img
    }

    func flattenedImage() -> CGImage? { compositeImage(preview: false) }

    func thumbnail(for layer: Layer) -> CGImage {
        if let c = thumbCache[layer.id], c.src === layer.image { return c.thumb }
        let t = IU.thumbnail(layer.image, maxSize: 72)
        thumbCache[layer.id] = (layer.image, t)
        return t
    }

    func maskThumbnail(for layer: Layer) -> CGImage? {
        guard let m = layer.mask else { return nil }
        if let c = maskThumbCache[layer.id], c.src === m { return c.thumb }
        let s = min(1, 72 / Double(max(m.width, m.height)))
        let t = IU.resampleMask(m, width: max(1, Int(Double(m.width) * s)), height: max(1, Int(Double(m.height) * s))) ?? m
        maskThumbCache[layer.id] = (m, t)
        return t
    }

    // MARK: Annulla / Ripeti

    private struct Snapshot {
        var canvasSize: CGSize
        var layers: [Layer]
        var activeLayerID: UUID?
        var selection: Selection?
        var name: String
    }

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var lastCoalesce: (key: String, time: Date)?
    var undoName: String? { undoStack.last?.name }

    private func snapshot(_ name: String) -> Snapshot {
        Snapshot(canvasSize: canvasSize, layers: layers, activeLayerID: activeLayerID, selection: selection, name: name)
    }

    /// Da chiamare PRIMA di ogni modifica. Con `coalesce` le modifiche ravvicinate (es. cursori) diventano un solo passo.
    func checkpoint(_ name: String, coalesce key: String? = nil) {
        if let key, let last = lastCoalesce, last.key == key, Date().timeIntervalSince(last.time) < 1.5 {
            lastCoalesce = (key: key, time: Date())
            isDirty = true
            return
        }
        lastCoalesce = key.map { (key: $0, time: Date()) }
        undoStack.append(snapshot(name))
        if undoStack.count > 60 { undoStack.removeFirst() }
        redoStack.removeAll()
        isDirty = true
        updateUndoFlags()
    }

    func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(snapshot(s.name))
        restore(s)
    }

    func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(snapshot(s.name))
        restore(s)
    }

    private func restore(_ s: Snapshot) {
        let sizeChanged = s.canvasSize != canvasSize
        canvasSize = s.canvasSize
        layers = s.layers
        activeLayerID = s.activeLayerID
        selection = s.selection
        cropRect = nil
        lastCoalesce = nil
        isDirty = true
        updateUndoFlags()
        if sizeChanged { requestFit() }
    }

    func resetHistory() {
        undoStack.removeAll()
        redoStack.removeAll()
        lastCoalesce = nil
        updateUndoFlags()
    }

    private func updateUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    // MARK: Creazione documento

    func newDocument(width: Int, height: Int, dpi: Double, background: RGBAColor?) {
        let size = CGSize(width: max(1, width), height: max(1, height))
        resetHistory()
        canvasSize = size
        self.dpi = dpi
        let bg = Layer(name: background == nil ? "Livello 1" : "Sfondo",
                       image: IU.solidImage(size: size, color: background?.cgColor))
        layers = [bg]
        activeLayerID = bg.id
        selection = nil
        fileURL = nil
        isDirty = false
        tool = .brush
        requestFit()
    }

    func loadImageDocument(_ image: CGImage, name: String, dpi: Double = 72) {
        resetHistory()
        canvasSize = CGSize(width: image.width, height: image.height)
        self.dpi = dpi
        let l = Layer(name: "Sfondo", image: image)
        layers = [l]
        activeLayerID = l.id
        selection = nil
        fileURL = nil
        untitledName = name
        isDirty = false
        tool = .move
        requestFit()
    }

    // MARK: Livelli

    func layerIndex(_ id: UUID) -> Int? { layers.firstIndex { $0.id == id } }

    func update(_ id: UUID, _ body: (inout Layer) -> Void) {
        guard let i = layerIndex(id) else { return }
        body(&layers[i])
    }

    /// Modifica il livello attivo registrando un passo di annullamento.
    func editActive(_ name: String, coalesce: String? = nil, _ body: (inout Layer) -> Void) {
        guard let id = activeLayerID, layerIndex(id) != nil else { return }
        checkpoint(name, coalesce: coalesce)
        update(id, body)
    }

    /// Controlla che ci sia un livello attivo modificabile.
    @discardableResult
    func requireActive(raster: Bool = false) -> Layer? {
        guard let l = activeLayer else { alert("Seleziona prima un livello."); return nil }
        if l.locked { alert("Il livello «\(l.name)» è bloccato."); return nil }
        if raster && l.kind != .raster {
            alert("«\(l.name)» è un livello \(l.kind == .text ? "di testo" : "forma"): rasterizzalo prima (Livello ▸ Rasterizza).")
            return nil
        }
        return l
    }

    func nextLayerName() -> String { "Livello \(layers.count + 1)" }

    func addLayer(_ layer: Layer) {
        if let i = activeIndex { layers.insert(layer, at: i + 1) } else { layers.append(layer) }
        activeLayerID = layer.id
    }

    func addImageLayer(_ image: CGImage, name: String, fitToCanvas: Bool) {
        var img = image
        if fitToCanvas, img.width > Int(canvasSize.width) || img.height > Int(canvasSize.height) {
            let s = min(canvasSize.width / CGFloat(img.width), canvasSize.height / CGFloat(img.height))
            img = IU.resampleLanczos(img, width: Int(CGFloat(img.width) * s), height: Int(CGFloat(img.height) * s)) ?? img
        }
        let off = CGPoint(x: ((canvasSize.width - CGFloat(img.width)) / 2).rounded(),
                          y: ((canvasSize.height - CGFloat(img.height)) / 2).rounded())
        addLayer(Layer(name: name, image: img, offset: off))
    }

    func newEmptyLayer() {
        guard !isEmpty else { return }
        checkpoint("Nuovo livello")
        addLayer(Layer(name: nextLayerName(), image: IU.solidImage(size: canvasSize, color: nil)))
    }

    func duplicateLayer() {
        guard let l = activeLayer else { return }
        checkpoint("Duplica livello")
        var c = l
        c.id = UUID()
        c.name = l.name + " copia"
        addLayer(c)
    }

    func deleteLayer() {
        guard let i = activeIndex else { return }
        guard layers.count > 1 else { alert("Il documento deve avere almeno un livello."); return }
        checkpoint("Elimina livello")
        layers.remove(at: i)
        activeLayerID = layers[max(0, i - 1)].id
    }

    func moveActiveLayer(up: Bool) {
        guard let i = activeIndex else { return }
        let j = up ? i + 1 : i - 1
        guard j >= 0, j < layers.count else { return }
        checkpoint("Ordine livelli")
        layers.swapAt(i, j)
    }

    /// Riordino dal pannello (che mostra i livelli dall'alto verso il basso).
    func moveLayer(id: UUID, toDisplayIndex displayIndex: Int) {
        guard let from = layerIndex(id) else { return }
        let target = layers.count - 1 - displayIndex
        guard target != from, target >= 0, target < layers.count else { return }
        checkpoint("Ordine livelli")
        let l = layers.remove(at: from)
        layers.insert(l, at: target)
    }

    func toggleVisibility(_ id: UUID) {
        checkpoint("Visibilità")
        update(id) { $0.visible.toggle() }
    }

    func toggleLock(_ id: UUID) { update(id) { $0.locked.toggle() } }

    func rename(_ id: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        checkpoint("Rinomina")
        update(id) { $0.name = n }
    }

    /// Area che contiene il livello con i suoi effetti, limitata attorno al quadro.
    private func bakeRect(for img: CIImage, layer: Layer) -> CGRect {
        let limit = canvasRect.union(layer.frame).insetBy(dx: -500, dy: -500)
        let e = img.extent
        return (e.isInfinite ? limit : e.intersection(limit)).integral
    }

    func mergeDown() {
        guard let i = activeIndex, i > 0 else { alert("Non c'è un livello sotto con cui unire."); return }
        let upper = layers[i], lower = layers[i - 1]
        guard !upper.locked, !lower.locked else { alert("Uno dei livelli è bloccato."); return }
        var lo = lower
        lo.blendMode = .normal
        let bottom = Compositor.rendered(lo)
        let top = upper.visible ? Compositor.rendered(upper) : CIImage.empty()
        let rect = canvasRect.union(lower.frame).union(upper.frame).integral
        let base = CIImage(color: CIColor.clear).cropped(to: rect)
        let merged = Compositor.blend(top, over: bottom.composited(over: base), mode: upper.blendMode)
        guard let img = IU.render(merged, rect: rect) else { return }
        checkpoint("Unisci sotto")
        var result = Layer(name: lower.name, image: img, offset: rect.origin)
        result.blendMode = lower.blendMode
        result.visible = lower.visible
        layers.remove(at: i)
        layers[i - 1] = result
        activeLayerID = result.id
    }

    func flatten() {
        guard layers.count > 1 || layers.first?.adjust.isIdentity == false else { return }
        guard let img = flattenedImage() else { return }
        checkpoint("Unisci tutto")
        let l = Layer(name: "Sfondo", image: img)
        layers = [l]
        activeLayerID = l.id
    }

    func rasterizeText() {
        guard let l = activeLayer, l.kind != .raster else { return }
        editActive("Rasterizza") { $0.kind = .raster; $0.text = nil; $0.shape = nil }
    }

    /// Applica ai pixel le regolazioni e gli effetti del livello attivo.
    func bakeAdjustments() {
        guard let l = requireActive() else { return }
        guard !l.adjust.isIdentity || l.effects.any else { return }
        var tmp = l
        tmp.mask = nil
        let img = Compositor.rendered(tmp, includeOpacity: false)
        let rect = bakeRect(for: img, layer: l)
        guard let out = IU.render(img, rect: rect) else { return }
        editActive("Applica regolazioni") {
            $0.image = out
            $0.offset = rect.origin
            $0.adjust = AdjustmentSettings()
            $0.effects = LayerEffects()
            $0.kind = .raster
            $0.text = nil
            $0.shape = nil
        }
    }

    func resetAdjustments() {
        editActive("Reimposta regolazioni") { $0.adjust = AdjustmentSettings() }
    }

    // MARK: Maschere di livello

    func addMaskFromSelection() {
        guard requireActive() != nil else { return }
        let m = selection?.mask ?? IU.fullMask(size: canvasSize)
        editActive("Aggiungi maschera") { $0.mask = m; $0.maskEnabled = true }
    }

    func invertMask() {
        guard let m = activeLayer?.mask, let inv = IU.invert(m) else { return }
        editActive("Inverti maschera") { $0.mask = inv }
    }

    func deleteMask() {
        guard activeLayer?.mask != nil else { return }
        editActive("Elimina maschera") { $0.mask = nil }
        editingMask = false
        viewMaskID = nil
    }

    func applyMask() {
        guard let l = requireActive(raster: true), let m = l.mask else { return }
        let ci = Compositor.applyMask(Compositor.content(of: l), mask: m)
        let rect = l.frame.intersection(canvasRect).integral
        guard let img = IU.render(ci, rect: rect) else { return }
        editActive("Applica maschera") { $0.image = img; $0.offset = rect.origin; $0.mask = nil }
    }

    func toggleMaskEnabled() {
        guard activeLayer?.mask != nil else { return }
        editActive("Attiva/disattiva maschera") { $0.maskEnabled.toggle() }
    }

    // MARK: Selezione

    func applySelection(mask newMask: CGImage, path: CGPath?, mode: SelectionMode) {
        var mask = newMask
        var outline = path
        if feather > 0 { mask = IU.feather(mask, radius: feather) ?? mask }
        if let cur = selection, mode != .replace {
            mask = IU.combine(cur.mask, mask, mode: mode) ?? mask
            outline = nil
        }
        checkpoint("Selezione")
        guard let bounds = IU.maskBounds(mask) else { selection = nil; return }
        if outline == nil { outline = IU.outline(for: mask) }
        selection = Selection(mask: mask, outline: outline, bounds: bounds)
    }

    func selectPath(_ path: CGPath, mode: SelectionMode) {
        guard let m = IU.maskImage(from: path, size: canvasSize) else { return }
        applySelection(mask: m, path: path, mode: mode)
    }

    func selectAll() {
        guard !isEmpty else { return }
        selectPath(CGPath(rect: canvasRect, transform: nil), mode: .replace)
    }

    func deselect() {
        guard selection != nil else { return }
        checkpoint("Deseleziona")
        selection = nil
    }

    func invertSelection() {
        guard !isEmpty else { return }
        let base = selection?.mask ?? IU.fullMask(size: canvasSize, value: 0)
        guard let base, let inv = IU.invert(base) else { return }
        checkpoint("Inverti selezione")
        guard let b = IU.maskBounds(inv) else { selection = nil; return }
        selection = Selection(mask: inv, outline: IU.outline(for: inv), bounds: b)
    }

    /// Selezione del soggetto con Apple Vision (tutti i soggetti o quello sotto il punto).
    func selectSubject(at docPoint: CGPoint?, mode: SelectionMode? = nil, thenMaskLayer: Bool = false) {
        guard let img = flattenedImage() else { return }
        let size = canvasSize
        let norm = docPoint.map { CGPoint(x: $0.x / size.width, y: $0.y / size.height) }
        let m = mode ?? selectionMode
        busy = "Ricerca del soggetto…"
        Task.detached(priority: .userInitiated) {
            let result = try? SubjectDetector.mask(for: img, at: norm)
            await MainActor.run {
                self.busy = nil
                guard let mask = result else {
                    self.alert(docPoint == nil ? "Nessun soggetto riconosciuto nell'immagine."
                                               : "Nessun soggetto in questo punto: prova a fare clic al centro dell'oggetto.")
                    return
                }
                self.applySelection(mask: mask, path: nil, mode: m)
                if thenMaskLayer { self.addMaskFromSelection() }
            }
        }
    }

    func removeBackground() {
        guard requireActive() != nil else { return }
        selectSubject(at: nil, mode: .replace, thenMaskLayer: true)
    }

    // MARK: Pittura

    /// Aggiorna l'anteprima del tratto. `buffer` è grande quanto il quadro.
    func updateStroke(buffer: CIImage, eraser: Bool, opacity: Double) {
        guard let l = activeLayer else { return }
        var s = buffer
        if let sel = selection { s = Compositor.applyMask(s, mask: sel.mask) }
        s = Compositor.withOpacity(s, opacity)
        let base = Compositor.content(of: l)
        let result: CIImage
        if eraser {
            let f = CIFilter.sourceOutCompositing()
            f.inputImage = base
            f.backgroundImage = s
            result = (f.outputImage ?? base).cropped(to: base.extent)
        } else {
            result = s.composited(over: base)
        }
        strokeOverride = (l.id, result)
    }

    func commitStroke(name: String) {
        guard let s = strokeOverride, let i = layerIndex(s.id) else { strokeOverride = nil; return }
        let rect = layers[i].frame.union(canvasRect).integral
        guard let img = IU.render(s.image, rect: rect) else { strokeOverride = nil; return }
        checkpoint(name)
        strokeOverride = nil
        layers[i].image = img
        layers[i].offset = rect.origin
    }

    func cancelStroke() { strokeOverride = nil }

    private func replaceContent(of id: UUID, with ci: CIImage, rect: CGRect, name: String) {
        guard let img = IU.render(ci, rect: rect) else { return }
        checkpoint(name)
        update(id) { $0.image = img; $0.offset = rect.integral.origin }
    }

    func fillSelection(with color: RGBAColor) {
        guard let l = requireActive(raster: true) else { return }
        var fill = CIImage(color: color.ciColor).cropped(to: canvasRect)
        if let sel = selection { fill = Compositor.applyMask(fill, mask: sel.mask) }
        replaceContent(of: l.id, with: fill.composited(over: Compositor.content(of: l)),
                       rect: l.frame.union(canvasRect), name: "Riempi")
    }

    func applyGradient(from a: CGPoint, to b: CGPoint) {
        guard let l = requireActive(raster: true) else { return }
        let f = CIFilter.linearGradient()
        f.point0 = a
        f.point1 = b
        f.color0 = fgColor.ciColor
        f.color1 = bgColor.ciColor
        guard var g = f.outputImage?.cropped(to: canvasRect) else { return }
        if let sel = selection { g = Compositor.applyMask(g, mask: sel.mask) }
        replaceContent(of: l.id, with: g.composited(over: Compositor.content(of: l)),
                       rect: l.frame.union(canvasRect), name: "Sfumatura")
    }

    /// Cancella il contenuto selezionato del livello attivo (tasto Canc).
    func clearSelectionContent() {
        guard let sel = selection, let l = requireActive(raster: true) else { return }
        let base = Compositor.content(of: l)
        let f = CIFilter.blendWithMask()
        f.inputImage = CIImage(color: CIColor.clear).cropped(to: base.extent)
        f.backgroundImage = base
        f.maskImage = IU.maskCI(sel.mask)
        guard let out = f.outputImage?.cropped(to: base.extent) else { return }
        replaceContent(of: l.id, with: out, rect: l.frame, name: "Cancella")
    }

    func pickColor(at p: CGPoint, background: Bool) {
        guard let img = flattenedImage(), let c = IU.sample(img, at: p) else { return }
        if background { bgColor = c } else { fgColor = c }
    }

    func swapColors() { (fgColor, bgColor) = (bgColor, fgColor) }
    func resetColors() { fgColor = .black; bgColor = .white }

    // MARK: Testo

    func addTextLayer(at p: CGPoint) {
        guard !isEmpty else { return }
        var props = TextProps()
        props.color = fgColor
        props.fontSize = max(24, (min(canvasSize.width, canvasSize.height) * 0.08).rounded())
        props.text = ""
        let img = TextRenderer.render(props)
        checkpoint("Testo")
        let pad = TextRenderer.pad(props)
        var l = Layer(name: "Testo", image: img,
                      offset: CGPoint(x: (p.x - pad).rounded(), y: (p.y - CGFloat(img.height) / 2).rounded()))
        l.kind = .text
        l.text = props
        addLayer(l)
    }

    func updateText(_ body: (inout TextProps) -> Void) {
        guard let l = activeLayer, l.kind == .text, var props = l.text else { return }
        body(&props)
        guard props != l.text else { return }
        let img = TextRenderer.render(props)
        let top = l.frame.maxY
        var x = l.offset.x
        // Il testo "punto" allineato al centro o a destra resta ancorato al suo punto di allineamento.
        if !props.isBox {
            switch props.align {
            case .center: x = l.frame.midX - CGFloat(img.width) / 2
            case .right: x = l.frame.maxX - CGFloat(img.width)
            default: break
            }
        }
        let name = String(props.text.prefix(30)).replacingOccurrences(of: "\n", with: " ")
        editActive("Modifica testo", coalesce: "text") {
            $0.text = props
            $0.image = img
            $0.offset = CGPoint(x: x.rounded(), y: top - CGFloat(img.height))
            $0.name = name.isEmpty ? "Testo" : name
        }
    }

    /// Nuovo testo in un riquadro (trascinando con lo strumento Testo).
    func addTextBox(rect: CGRect) {
        guard !isEmpty else { return }
        var props = TextProps()
        props.color = fgColor
        props.fontSize = max(12, min(rect.height * 0.25, (min(canvasSize.width, canvasSize.height) * 0.06).rounded()))
        props.text = ""
        props.boxWidth = Double(rect.width.rounded())
        props.boxHeight = Double(rect.height.rounded())
        let img = TextRenderer.render(props)
        checkpoint("Testo")
        var l = Layer(name: "Testo", image: img, offset: rect.integral.origin)
        l.kind = .text
        l.text = props
        addLayer(l)
    }

    /// Ridimensiona il riquadro del testo (il testo va a capo di nuovo).
    func resizeTextBox(_ id: UUID, to frame: CGRect) {
        guard let i = layerIndex(id), var props = layers[i].text else { return }
        let r = frame.integral
        props.boxWidth = Double(max(8, r.width))
        props.boxHeight = Double(max(8, r.height))
        let img = TextRenderer.render(props)
        update(id) {
            $0.text = props
            $0.image = img
            $0.offset = r.origin
        }
    }

    /// Cambia il testo di un livello specifico durante la modifica sulla tela.
    func setText(_ id: UUID, _ text: String) {
        guard activeLayerID == id else { return }
        updateText { $0.text = text }
    }

    // MARK: Immagine e quadro

    func applyCrop() {
        guard let r = cropRect?.integral.intersection(canvasRect), r.width >= 1, r.height >= 1 else { return }
        checkpoint("Ritaglia")
        cropRect = nil
        setCanvas(to: r)
    }

    func cropToSelection() {
        guard let sel = selection else { alert("Non c'è nessuna selezione."); return }
        let r = sel.bounds.integral.intersection(canvasRect)
        guard r.width >= 1 else { return }
        checkpoint("Ritaglia alla selezione")
        setCanvas(to: r)
    }

    private func setCanvas(to r: CGRect) {
        let newSize = r.size
        layers = layers.map { src in
            var l = src
            l.offset = CGPoint(x: l.offset.x - r.minX, y: l.offset.y - r.minY)
            if let m = l.mask { l.mask = IU.reframeMask(m, newSize: newSize, offset: CGPoint(x: -r.minX, y: -r.minY)) }
            return l
        }
        canvasSize = newSize
        selection = nil
        requestFit()
    }

    func resizeCanvas(width: Int, height: Int) {
        let newSize = CGSize(width: max(1, width), height: max(1, height))
        guard newSize != canvasSize else { return }
        let dx = ((newSize.width - canvasSize.width) / 2).rounded()
        let dy = ((newSize.height - canvasSize.height) / 2).rounded()
        checkpoint("Dimensione quadro")
        layers = layers.map { src in
            var l = src
            l.offset = CGPoint(x: l.offset.x + dx, y: l.offset.y + dy)
            if let m = l.mask { l.mask = IU.reframeMask(m, newSize: newSize, offset: CGPoint(x: dx, y: dy)) }
            return l
        }
        canvasSize = newSize
        selection = nil
        requestFit()
    }

    /// Ricampiona tutti i livelli (senza registrare l'annullamento: lo fa chi chiama).
    private func resampleAll(width: Int, height: Int) {
        let sx = CGFloat(width) / canvasSize.width
        let sy = CGFloat(height) / canvasSize.height
        layers = layers.map { src in
            var l = src
            if l.kind == .text, var t = l.text {
                t.fontSize *= Double(sy)
                l.text = t
                l.image = TextRenderer.render(t)
            } else if l.kind == .shape, var sh = l.shape {
                sh.x *= Double(sx); sh.width *= Double(sx)
                sh.y *= Double(sy); sh.height *= Double(sy)
                sh.strokeWidth *= Double(sy)
                sh.radii = sh.radii.map { $0 * Double(sy) }
                l.shape = sh
                let r = ShapeRenderer.render(sh)
                l.image = r.image
                if let m = l.mask { l.mask = IU.resampleMask(m, width: width, height: height) }
                l.offset = r.origin
                return l
            } else {
                let w = max(1, Int((CGFloat(l.image.width) * sx).rounded()))
                let h = max(1, Int((CGFloat(l.image.height) * sy).rounded()))
                l.image = IU.resampleLanczos(l.image, width: w, height: h) ?? l.image
            }
            l.offset = CGPoint(x: (l.offset.x * sx).rounded(), y: (l.offset.y * sy).rounded())
            if let m = l.mask { l.mask = IU.resampleMask(m, width: width, height: height) }
            let k = Double(sy)
            l.effects.dropShadow.distance *= k; l.effects.dropShadow.size *= k
            l.effects.innerShadow.distance *= k; l.effects.innerShadow.size *= k
            l.effects.outerGlow.size *= k; l.effects.innerGlow.size *= k
            l.effects.bevel.size *= k; l.effects.stroke.size *= k
            return l
        }
        canvasSize = CGSize(width: width, height: height)
        selection = nil
        requestFit()
    }

    func resizeImage(width: Int, height: Int, dpi newDPI: Double) {
        guard width >= 1, height >= 1 else { return }
        if width == Int(canvasSize.width) && height == Int(canvasSize.height) {
            if newDPI != dpi { checkpoint("Risoluzione"); dpi = newDPI }
            return
        }
        checkpoint("Dimensione immagine")
        dpi = newDPI
        resampleAll(width: width, height: height)
    }

    func transformCanvas(_ kind: CanvasTransform) {
        guard !isEmpty else { return }
        let W = canvasSize.width, H = canvasSize.height
        var newSize = canvasSize
        let t: CGAffineTransform
        let name: String
        switch kind {
        case .rotateCW:
            t = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: W); newSize = CGSize(width: H, height: W); name = "Ruota 90° orario"
        case .rotateCCW:
            t = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: H, ty: 0); newSize = CGSize(width: H, height: W); name = "Ruota 90° antiorario"
        case .rotate180:
            t = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: W, ty: H); name = "Ruota 180°"
        case .flipH:
            t = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: W, ty: 0); name = "Rifletti orizzontale"
        case .flipV:
            t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: H); name = "Rifletti verticale"
        }
        let newRect = CGRect(origin: .zero, size: newSize)
        checkpoint(name)
        layers = layers.map { src in
            var l = src
            let ci = Compositor.content(of: l).transformed(by: t)
            let r = ci.extent.integral
            if let img = IU.render(ci, rect: r) {
                l.image = img
                l.offset = r.origin
            }
            l.kind = .raster
            l.text = nil
            l.shape = nil
            if let m = l.mask {
                l.mask = IU.renderMask(IU.maskCI(m).transformed(by: t), rect: newRect)
            }
            return l
        }
        canvasSize = newSize
        selection = nil
        requestFit()
    }

    func transformLayer(scaleX: Double, scaleY: Double, rotation: Double, flipH: Bool, flipV: Bool) {
        guard let l = requireActive() else { return }
        let c = CGPoint(x: l.frame.midX, y: l.frame.midY)
        let t = CGAffineTransform(translationX: c.x, y: c.y)
            .rotated(by: CGFloat(rotation * .pi / 180))
            .scaledBy(x: CGFloat(scaleX * (flipH ? -1 : 1)), y: CGFloat(scaleY * (flipV ? -1 : 1)))
            .translatedBy(x: -c.x, y: -c.y)
        let ci = Compositor.content(of: l).transformed(by: t)
        let r = ci.extent.integral
        guard r.width >= 1, r.height >= 1, let img = IU.render(ci, rect: r) else { return }
        editActive("Trasforma livello") {
            $0.image = img
            $0.offset = r.origin
            $0.kind = .raster
            $0.text = nil
            $0.shape = nil
        }
    }

    func nudgeActive(dx: CGFloat, dy: CGFloat) {
        guard let l = activeLayer, !l.locked else { return }
        checkpoint("Sposta", coalesce: "nudge")
        moveLayer(l.id, dx: dx, dy: dy)
    }

    /// Sposta un livello (per le forme aggiorna anche la geometria vettoriale).
    func moveLayer(_ id: UUID, dx: CGFloat, dy: CGFloat) {
        let rx = dx.rounded(), ry = dy.rounded()
        guard rx != 0 || ry != 0 else { return }
        update(id) {
            $0.offset = CGPoint(x: $0.offset.x + rx, y: $0.offset.y + ry)
            if var s = $0.shape { s.x += Double(rx); s.y += Double(ry); $0.shape = s }
        }
    }

    /// Anteprima di spostamento durante il trascinamento (non aggiorna l'interfaccia, solo il disegno).
    func setMovePreview(_ deltas: [UUID: CGPoint]) { movePreview = deltas }

    func commitMovePreview() {
        let d = movePreview
        movePreview = [:]
        for (id, delta) in d { moveLayer(id, dx: delta.x, dy: delta.y) }
    }

    // MARK: Appunti

    func copySelection(cut: Bool = false) {
        guard let l = activeLayer else { return }
        var ci = Compositor.content(of: l)
        var rect = l.frame.intersection(canvasRect)
        if let sel = selection {
            ci = Compositor.applyMask(ci, mask: sel.mask)
            rect = rect.intersection(sel.bounds)
        }
        guard rect.width >= 1, let img = IU.render(ci, rect: rect) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([NSImage(cgImage: img, size: .zero)])
        if cut, selection != nil { clearSelectionContent() }
    }

    func paste() {
        guard let ns = NSImage(pasteboard: NSPasteboard.general),
              let cg = ns.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let img = IU.normalize(cg) else { alert("Negli appunti non c'è un'immagine."); return }
        if isEmpty {
            loadImageDocument(img, name: "Dagli appunti")
        } else {
            checkpoint("Incolla")
            addImageLayer(img, name: "Incollato", fitToCanvas: false)
        }
    }

    // MARK: File

    func load(url: URL) -> Bool {
        do {
            if url.pathExtension.lowercased() == SMGPhotoFile.fileExtension {
                let data = try Data(contentsOf: url)
                let c = try SMGPhotoFile.decode(data)
                resetHistory()
                canvasSize = c.canvasSize
                dpi = c.dpi
                layers = c.layers
                activeLayerID = c.activeLayerID ?? c.layers.last?.id
                selection = nil
                fileURL = url
                isDirty = false
                tool = .move
                requestFit()
            } else {
                guard let img = IU.loadImage(url: url) else { throw AIError("Formato immagine non supportato.") }
                loadImageDocument(img, name: url.deletingPathExtension().lastPathComponent, dpi: IU.dpi(of: url) ?? 72)
            }
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            return true
        } catch {
            alert("Impossibile aprire «\(url.lastPathComponent)»: \(error.localizedDescription)")
            return false
        }
    }

    func save(as saveAs: Bool) {
        guard !isEmpty else { return }
        var target = fileURL
        if saveAs || target == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [SMGPhotoFile.utType]
            panel.nameFieldStringValue = displayName + "." + SMGPhotoFile.fileExtension
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let u = panel.url else { return }
            target = u
        }
        guard let url = target else { return }
        do {
            let contents = SMGPhotoFile.Contents(canvasSize: canvasSize, dpi: dpi, layers: layers, activeLayerID: activeLayerID)
            let data = try SMGPhotoFile.encode(contents, preview: flattenedImage())
            try data.write(to: url, options: .atomic)
            fileURL = url
            isDirty = false
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        } catch {
            alert("Salvataggio non riuscito: \(error.localizedDescription)")
        }
    }

    /// Chiede se salvare le modifiche. Restituisce false se l'utente annulla.
    func confirmClose() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Vuoi salvare le modifiche a «\(displayName)»?"
        alert.informativeText = "Se non salvi, le modifiche andranno perse."
        alert.addButton(withTitle: "Salva")
        alert.addButton(withTitle: "Annulla")
        alert.addButton(withTitle: "Non salvare")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            save(as: false)
            return !isDirty
        case .alertThirdButtonReturn:
            return true
        default:
            return false
        }
    }

    func importAsLayer() {
        guard !isEmpty else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        var first = true
        for url in panel.urls {
            guard let img = IU.loadImage(url: url) else { continue }
            if first { checkpoint("Importa immagine"); first = false }
            addImageLayer(img, name: url.deletingPathExtension().lastPathComponent, fitToCanvas: true)
        }
    }

    func export(options: ExportOptions) {
        guard let img = flattenedImage() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [options.format.utType]
        let suffix = options.colorMode == .cmyk ? "_CMYK" : ""
        panel.nameFieldStringValue = displayName + suffix + "." + options.format.fileExtension
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Exporter.export(img, options: options, to: url)
        } catch {
            alert("Esportazione non riuscita: \(error.localizedDescription)")
        }
    }
}
