import Foundation
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins

enum TransformMode: String, CaseIterable, Identifiable {
    case free, perspective, distort
    var id: String { rawValue }
    var title: String {
        switch self {
        case .free: "Libera"
        case .perspective: "Prospettiva"
        case .distort: "Distorci"
        }
    }
}

enum AlignTarget: String, CaseIterable, Identifiable {
    case canvas, selection, layers
    var id: String { rawValue }
    var title: String {
        switch self {
        case .canvas: "Quadro"
        case .selection: "Selezione"
        case .layers: "Livelli selezionati"
        }
    }
}

enum AlignEdge: CaseIterable {
    case left, hCenter, right, top, vCenter, bottom
    var icon: String {
        switch self {
        case .left: "align.horizontal.left"
        case .hCenter: "align.horizontal.center"
        case .right: "align.horizontal.right"
        case .top: "align.vertical.top"
        case .vCenter: "align.vertical.center"
        case .bottom: "align.vertical.bottom"
        }
    }
    var title: String {
        switch self {
        case .left: "Allinea a sinistra"
        case .hCenter: "Allinea al centro orizzontale"
        case .right: "Allinea a destra"
        case .top: "Allinea in alto"
        case .vCenter: "Allinea al centro verticale"
        case .bottom: "Allinea in basso"
        }
    }
}

/// Quadrilatero di trasformazione (coordinate del documento): basso-sx, basso-dx, alto-dx, alto-sx.
struct Quad: Equatable {
    var bl: CGPoint, br: CGPoint, tr: CGPoint, tl: CGPoint
    init(rect r: CGRect) {
        bl = CGPoint(x: r.minX, y: r.minY); br = CGPoint(x: r.maxX, y: r.minY)
        tr = CGPoint(x: r.maxX, y: r.maxY); tl = CGPoint(x: r.minX, y: r.maxY)
    }
    var corners: [CGPoint] {
        get { [bl, br, tr, tl] }
        set { bl = newValue[0]; br = newValue[1]; tr = newValue[2]; tl = newValue[3] }
    }
    var center: CGPoint {
        CGPoint(x: (bl.x + br.x + tr.x + tl.x) / 4, y: (bl.y + br.y + tr.y + tl.y) / 4)
    }
    var bounds: CGRect {
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
    func applying(_ t: CGAffineTransform) -> Quad {
        var q = self
        q.corners = corners.map { $0.applying(t) }
        return q
    }
}

extension EditorDocument {

    // MARK: Selezione multipla

    var arrangedIDs: [UUID] {
        var ids = selectedLayerIDs
        if let a = activeLayerID { ids.insert(a) }
        return layers.filter { ids.contains($0.id) }.map(\.id)
    }

    func toggleLayerSelection(_ id: UUID) {
        if selectedLayerIDs.contains(id) { selectedLayerIDs.remove(id) } else { selectedLayerIDs.insert(id) }
        if let a = activeLayerID, a != id { selectedLayerIDs.insert(a) }
        activeLayerID = id
    }

    func selectOnly(_ id: UUID) {
        selectedLayerIDs = []
        activeLayerID = id
        editingMask = false
    }

    /// Clic sulla miniatura della maschera: la seleziona per dipingerci sopra.
    func targetMask(_ id: UUID) {
        selectedLayerIDs = []
        activeLayerID = id
        editingMask = true
        if !tool.usesBrush { tool = .maskBrush }
    }

    /// ⌘ clic sulla miniatura: carica la maschera come selezione.
    func loadMaskAsSelection(_ id: UUID) {
        guard let m = layers.first(where: { $0.id == id })?.mask else { return }
        checkpoint("Selezione dalla maschera")
        guard let b = IU.maskBounds(m) else { selection = nil; return }
        selection = Selection(mask: m, outline: IU.outline(for: m), bounds: b)
    }

    /// ⌥ clic sulla miniatura: mostra/nasconde la vista della sola maschera.
    func toggleMaskView(_ id: UUID) {
        viewMaskID = viewMaskID == id ? nil : id
    }

    /// Rettangolo dei pixel visibili di un livello (coordinate del documento).
    func contentBounds(_ l: Layer) -> CGRect? {
        guard let r = IU.alphaBounds(l.image) else { return nil }
        let d = movePreview[l.id] ?? .zero
        return r.offsetBy(dx: l.offset.x + d.x, dy: l.offset.y + d.y)
    }

    // MARK: Allinea e distribuisci

    func align(_ edge: AlignEdge) {
        let ids = arrangedIDs.filter { id in layers.first { $0.id == id }?.locked == false }
        guard !ids.isEmpty else { alert("Seleziona un livello non bloccato."); return }
        let boxes = ids.compactMap { id -> (UUID, CGRect)? in
            guard let l = layers.first(where: { $0.id == id }), let b = contentBounds(l) else { return nil }
            return (id, b)
        }
        guard !boxes.isEmpty else { return }
        let ref: CGRect
        switch alignTarget {
        case .canvas:
            ref = canvasRect
        case .selection:
            guard let s = selection else { alert("Non c'è una selezione: crea una selezione oppure allinea al quadro."); return }
            ref = s.bounds
        case .layers:
            if boxes.count < 2 { ref = canvasRect }
            else { ref = boxes.dropFirst().reduce(boxes[0].1) { $0.union($1.1) } }
        }
        checkpoint("Allinea")
        for (id, b) in boxes {
            var dx: CGFloat = 0, dy: CGFloat = 0
            switch edge {
            case .left: dx = ref.minX - b.minX
            case .hCenter: dx = ref.midX - b.midX
            case .right: dx = ref.maxX - b.maxX
            case .top: dy = ref.maxY - b.maxY
            case .vCenter: dy = ref.midY - b.midY
            case .bottom: dy = ref.minY - b.minY
            }
            moveLayer(id, dx: dx, dy: dy)
        }
    }

    /// Spazi uguali tra i centri dei livelli selezionati (almeno 3).
    func distribute(horizontal: Bool) {
        let boxes = arrangedIDs.compactMap { id -> (UUID, CGRect)? in
            guard let l = layers.first(where: { $0.id == id }), !l.locked, let b = contentBounds(l) else { return nil }
            return (id, b)
        }
        guard boxes.count >= 3 else { alert("Per distribuire seleziona almeno 3 livelli (⌘ clic nel pannello Livelli)."); return }
        let sorted = boxes.sorted { horizontal ? $0.1.midX < $1.1.midX : $0.1.midY < $1.1.midY }
        let first = horizontal ? sorted.first!.1.midX : sorted.first!.1.midY
        let last = horizontal ? sorted.last!.1.midX : sorted.last!.1.midY
        let step = (last - first) / CGFloat(sorted.count - 1)
        checkpoint("Distribuisci")
        for (i, (id, b)) in sorted.enumerated() {
            let target = first + step * CGFloat(i)
            let d = target - (horizontal ? b.midX : b.midY)
            moveLayer(id, dx: horizontal ? d : 0, dy: horizontal ? 0 : d)
        }
    }

    // MARK: Gabbia di trasformazione

    /// Contenuto del livello trasformato sul quadrilatero (anteprima o definitivo).
    func transformedContent(_ l: Layer, source: CGRect, quad q: Quad) -> CIImage {
        let local = CGRect(x: source.minX - l.offset.x, y: source.minY - l.offset.y,
                           width: source.width, height: source.height)
        let img = CIImage(cgImage: l.image).cropped(to: local)
            .transformed(by: CGAffineTransform(translationX: -local.minX, y: -local.minY))
        let f = CIFilter.perspectiveTransform()
        f.inputImage = img
        f.topLeft = q.tl; f.topRight = q.tr; f.bottomRight = q.br; f.bottomLeft = q.bl
        return f.outputImage ?? img
    }

    func previewTransform(_ id: UUID, source: CGRect, quad: Quad) {
        guard let l = layers.first(where: { $0.id == id }) else { return }
        transformOverride = (id, transformedContent(l, source: source, quad: quad))
    }

    func cancelTransform() {
        transformOverride = nil
        transformActive = false
    }

    func commitTransform(_ id: UUID, source: CGRect, quad: Quad) {
        defer { transformOverride = nil; transformActive = false }
        guard let l = layers.first(where: { $0.id == id }) else { return }
        if quad == Quad(rect: source) { return }
        // Solo spostamento: non ricampiona (nessuna perdita di qualità).
        let d = CGPoint(x: quad.bl.x - source.minX, y: quad.bl.y - source.minY)
        if quad == Quad(rect: source.offsetBy(dx: d.x, dy: d.y)) {
            checkpoint("Sposta")
            moveLayer(id, dx: d.x, dy: d.y)
            return
        }
        let ci = transformedContent(l, source: source, quad: quad)
        let r = ci.extent.integral
        guard r.width >= 1, r.height >= 1, r.width * r.height < 400_000_000, let img = IU.render(ci, rect: r) else { return }
        checkpoint("Trasformazione")
        update(id) {
            $0.image = img
            $0.offset = r.origin
            $0.kind = .raster
            $0.text = nil
        }
    }
}
