import SwiftUI
import AppKit
import Combine

struct CanvasRepresentable: NSViewRepresentable {
    @ObservedObject var doc: EditorDocument

    func makeNSView(context: Context) -> CanvasNSView { CanvasNSView(doc: doc) }

    func updateNSView(_ view: CanvasNSView, context: Context) {
        view.needsDisplay = true
        view.window?.invalidateCursorRects(for: view)
        view.syncTextEditor()
        view.syncTransform()
    }
}

/// Buffer di un tratto di pennello/gomma, grande quanto il quadro.
final class StrokeSession {
    let ctx: CGContext
    let radius: CGFloat
    private let gradient: CGGradient?
    private var last: CGPoint?
    private var dirty: CGRect = .null

    init?(canvas: CGSize, size: Double, hardness: Double, color: RGBAColor) {
        guard let c = IU.rgbaContext(width: Int(canvas.width), height: Int(canvas.height)) else { return nil }
        ctx = c
        radius = max(0.5, CGFloat(size) / 2)
        let solid = CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: 1)
        let clear = CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: 0)
        if hardness < 0.98 {
            gradient = CGGradient(colorsSpace: IU.sRGB, colors: [solid, solid, clear] as CFArray,
                                  locations: [0, CGFloat(max(0, hardness)), 1])
        } else {
            gradient = nil
        }
        ctx.setFillColor(solid)
    }

    func dab(at p: CGPoint) {
        dirty = dirty.union(CGRect(x: p.x - radius - 2, y: p.y - radius - 2, width: radius * 2 + 4, height: radius * 2 + 4))
        if let g = gradient {
            ctx.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: radius, options: [])
        } else {
            ctx.fillEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
        }
        last = p
    }

    func line(to p: CGPoint) {
        guard let l = last else { dab(at: p); return }
        let dist = hypot(p.x - l.x, p.y - l.y)
        let step = max(1, radius * 0.25)
        guard dist >= step else { return }
        let n = Int(dist / step)
        for i in 1...n {
            let t = CGFloat(i) / CGFloat(n)
            dab(at: CGPoint(x: l.x + (p.x - l.x) * t, y: l.y + (p.y - l.y) * t))
        }
    }

    func image() -> CGImage? { ctx.makeImage() }

    /// Vista diretta sulla memoria del tratto (senza copiarla a ogni movimento del mouse).
    /// Solo la zona già dipinta: alla scheda grafica arriva molto meno dati a ogni movimento.
    func ciImage() -> CIImage {
        let full = CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height)
        let r = dirty.intersection(full).integral
        guard let data = ctx.data, !r.isNull, r.width >= 1, r.height >= 1 else { return CIImage.empty() }
        // Strisce di righe intere: solo l'altezza della zona dipinta viene inviata alla scheda grafica.
        let bpr = ctx.bytesPerRow
        let topRow = max(0, ctx.height - Int(r.maxY))
        let rows = min(Int(r.height), ctx.height - topRow)
        let d = Data(bytesNoCopy: data.advanced(by: topRow * bpr), count: rows * bpr, deallocator: .none)
        return CIImage(bitmapData: d, bytesPerRow: bpr, size: CGSize(width: ctx.width, height: rows),
                       format: .RGBA8, colorSpace: IU.sRGB)
            .transformed(by: CGAffineTransform(translationX: 0, y: CGFloat(ctx.height - topRow - rows)))
    }
}

/// Area di lavoro: disegna il documento e gestisce mouse, tastiera, zoom.
final class CanvasNSView: NSView {
    let doc: EditorDocument
    private(set) var zoom: CGFloat = 1
    private var origin: CGPoint = .zero          // posizione (in vista) dell'angolo in basso a sinistra del quadro
    private var didInitialFit = false
    private var bag = Set<AnyCancellable>()
    private var antsPhase: CGFloat = 0
    private var antsTimer: Timer?
    private var mouseDoc: CGPoint?

    private var dragStartView: CGPoint = .zero
    private var dragStartDoc: CGPoint = .zero
    private var dragCurrentDoc: CGPoint = .zero
    private var lassoPoints: [CGPoint] = []
    private var layerStartOffset: CGPoint = .zero
    private var movingLayerID: UUID?
    private var stroke: StrokeSession?
    private var dragMode: SelectionMode = .replace
    private var spaceDown = false
    private var panning = false
    private var isDragging = false
    private var trackingArea: NSTrackingArea?

    // Gabbia di trasformazione
    fileprivate enum TDrag { case none, move, rotate(startAngle: CGFloat), handle(Int) }
    fileprivate struct TSession {
        let id: UUID
        let source: CGRect
        var quad: Quad
        var startQuad: Quad
        var drag: TDrag = .none
        var isShape = false
    }
    fileprivate var tsession: TSession?
    private var moveStarts: [UUID: CGPoint] = [:]

    // Lazo poligonale e forme
    private var polyPoints: [CGPoint] = []
    private var polyMode: SelectionMode = .replace
    private var cornerDrag: (id: UUID, index: Int, alone: Bool)?

    // Testo sulla tela
    private enum TextDrag { case none, create, resize(handle: Int, start: CGRect, id: UUID) }
    private var textDrag: TextDrag = .none
    private var textEditor: CanvasTextView?
    private var editingID: UUID?
    private var appliedStyle: TextProps?
    private var pendingTextWork: DispatchWorkItem?

    init(doc: EditorDocument) {
        self.doc = doc
        super.init(frame: .zero)
        wantsLayer = true
        // Da macOS 14 le viste non ritagliano più il disegno ai propri bordi: senza questo
        // l'immagine spostata finirebbe sopra la barra degli strumenti.
        clipsToBounds = true
        layer?.masksToBounds = true
        doc.viewCommands.sink { [weak self] c in
            MainActor.assumeIsolated { self?.handle(c) }
        }.store(in: &bag)
    }

    private func startTimer() {
        antsTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.doc.selection != nil else { return }
                self.antsPhase += 1
                self.needsDisplay = true
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non supportato") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            antsTimer?.invalidate()
            antsTimer = nil
        } else if antsTimer == nil {
            startTimer()
        }
    }

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Coordinate e zoom

    private func docToView(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + p.x * zoom, y: origin.y + p.y * zoom) }
    private func viewToDoc(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - origin.x) / zoom, y: (p.y - origin.y) / zoom) }
    private func loc(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    private var viewTransform: CGAffineTransform {
        CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: zoom, y: zoom)
    }

    override func layout() {
        super.layout()
        if !didInitialFit, bounds.width > 10, doc.canvasSize.width > 0 {
            didInitialFit = true
            fit()
        }
    }

    private func handle(_ c: ViewCommand) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        switch c {
        case .fit: fit()
        case .actual: setZoom(1, around: center)
        case .zoomIn: setZoom(zoom * 1.25, around: center)
        case .zoomOut: setZoom(zoom / 1.25, around: center)
        case .beginTransform: beginTransform(handle: nil, at: nil)
        case .commitTransform: commitTransform()
        case .cancelTransform: cancelTransform()
        }
    }

    private func fit() {
        let cs = doc.canvasSize
        guard cs.width > 0, cs.height > 0, bounds.width > 20, bounds.height > 20 else { return }
        zoom = max(0.01, min((bounds.width - 40) / cs.width, (bounds.height - 40) / cs.height, 4))
        origin = CGPoint(x: ((bounds.width - cs.width * zoom) / 2).rounded(),
                         y: ((bounds.height - cs.height * zoom) / 2).rounded())
        publishZoom()
        needsDisplay = true
        layoutTextEditor()
    }

    private func setZoom(_ z: CGFloat, around vp: CGPoint) {
        let nz = min(64, max(0.02, z))
        let dp = viewToDoc(vp)
        zoom = nz
        origin = CGPoint(x: vp.x - dp.x * nz, y: vp.y - dp.y * nz)
        publishZoom()
        needsDisplay = true
        layoutTextEditor()
    }

    private func publishZoom() {
        let z = zoom
        let status = doc.status
        Task { @MainActor in status.zoom = z }
    }

    // MARK: Disegno

    private static let checker: NSColor = {
        let img = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in
            NSColor(white: 1, alpha: 1).setFill()
            NSBezierPath(rect: r).fill()
            NSColor(white: 0.82, alpha: 1).setFill()
            NSBezierPath(rect: NSRect(x: 0, y: 0, width: 8, height: 8)).fill()
            NSBezierPath(rect: NSRect(x: 8, y: 8, width: 8, height: 8)).fill()
            return true
        }
        return NSColor(patternImage: img)
    }()

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(NSColor(calibratedWhite: 0.14, alpha: 1).cgColor)
        ctx.fill(bounds)
        let cs = doc.canvasSize
        guard cs.width > 0 else { return }
        let docRect = CGRect(x: origin.x, y: origin.y, width: cs.width * zoom, height: cs.height * zoom)

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 14, color: NSColor.black.withAlphaComponent(0.7).cgColor)
        ctx.setFillColor(CGColor.white)
        ctx.fill(docRect)
        ctx.restoreGState()

        NSGraphicsContext.saveGraphicsState()
        Self.checker.setFill()
        NSBezierPath(rect: docRect).fill()
        NSGraphicsContext.restoreGraphicsState()

        if let (img, rect) = displayImage(docRect: docRect) {
            ctx.interpolationQuality = .none
            ctx.draw(img, in: rect)
        }

        drawSelection(ctx)
        drawToolOverlay(ctx, docRect: docRect)
    }

    private struct DisplayKey: Equatable {
        var version: Int
        var lod: Bool
        var zoom: CGFloat
        var origin: CGPoint
        var visible: CGRect
        var backing: CGFloat
    }
    private var displayCache: (key: DisplayKey, image: CGImage)?

    /// Disegna solo la parte visibile, alla risoluzione dello schermo, partendo da copie ridotte
    /// dei livelli quando lo zoom è basso. È ciò che rende fluido il programma con immagini grandi.
    private func displayImage(docRect: CGRect) -> (CGImage, CGRect)? {
        let vis = docRect.intersection(bounds).integral
        guard vis.width >= 1, vis.height >= 1 else { return nil }
        let backing = window?.backingScaleFactor ?? 2
        let lod = doc.isInteracting
        let key = DisplayKey(version: doc.contentVersion, lod: lod, zoom: zoom, origin: origin, visible: vis, backing: backing)
        if let c = displayCache, c.key == key { return (c.image, vis) }

        let p = zoom * backing                      // pixel dello schermo per pixel del documento
        var level = 0
        var s: CGFloat = 1
        while s / 2 >= p && level < 6 { s /= 2; level += 1 }
        // Durante i trascinamenti: anteprima a metà risoluzione (torna nitida al rilascio).
        if lod && level < 6 && max(doc.canvasSize.width, doc.canvasSize.height) * s > 1200 { s /= 2; level += 1 }
        var ci = doc.compositeCI(level: level)
        if zoom >= 2 { ci = ci.samplingNearest() }
        let docMinX = (vis.minX - origin.x) / zoom
        let docMinY = (vis.minY - origin.y) / zoom
        ci = ci.transformed(by: CGAffineTransform(scaleX: p / s, y: p / s))
            .transformed(by: CGAffineTransform(translationX: -docMinX * p, y: -docMinY * p))
        let rect = CGRect(x: 0, y: 0, width: (vis.width * backing).rounded(), height: (vis.height * backing).rounded())
        guard let img = IU.render(ci, rect: rect) else { return nil }
        displayCache = (key, img)
        return (img, vis)
    }

    private func drawSelection(_ ctx: CGContext) {
        guard let sel = doc.selection else { return }
        var t = viewTransform
        let path = sel.outline?.copy(using: &t) ?? CGPath(rect: sel.bounds.applying(t), transform: nil)
        ctx.saveGState()
        ctx.setLineWidth(1)
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor.white)
        ctx.strokePath()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor.black)
        ctx.setLineDash(phase: antsPhase, lengths: [4, 4])
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func dashed(_ ctx: CGContext, _ path: CGPath) {
        ctx.saveGState()
        ctx.setLineWidth(1)
        ctx.addPath(path); ctx.setStrokeColor(CGColor.white); ctx.strokePath()
        ctx.addPath(path); ctx.setStrokeColor(CGColor.black); ctx.setLineDash(phase: 0, lengths: [4, 4]); ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawToolOverlay(_ ctx: CGContext, docRect: CGRect) {
        let tool = doc.tool
        if isDragging && !panning {
            let a = docToView(dragStartDoc), b = docToView(dragCurrentDoc)
            let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            switch tool {
            case .marquee: dashed(ctx, CGPath(rect: r, transform: nil))
            case .ellipse: dashed(ctx, CGPath(ellipseIn: r, transform: nil))
            case .shape where cornerDrag == nil:
                let s = draftShape(from: dragStartDoc, to: dragCurrentDoc, flags: NSEvent.modifierFlags)
                var t = viewTransform
                if let p = ShapeRenderer.docPath(s).copy(using: &t) { dashed(ctx, p) }
            case .lasso where lassoPoints.count > 1:
                let p = CGMutablePath()
                p.addLines(between: lassoPoints.map { docToView($0) })
                dashed(ctx, p)
            case .text:
                if case .create = textDrag, r.width > 3 { dashed(ctx, CGPath(rect: r, transform: nil)) }
            case .gradient:
                ctx.saveGState()
                ctx.setStrokeColor(CGColor.white); ctx.setLineWidth(2)
                ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
                ctx.setFillColor(CGColor.white)
                ctx.fillEllipse(in: CGRect(x: a.x - 4, y: a.y - 4, width: 8, height: 8))
                ctx.fillEllipse(in: CGRect(x: b.x - 4, y: b.y - 4, width: 8, height: 8))
                ctx.restoreGState()
            default: break
            }
        }

        if tool == .crop, let cr = doc.cropRect {
            let r = cr.applying(viewTransform)
            ctx.saveGState()
            let outside = CGMutablePath()
            outside.addRect(docRect)
            outside.addRect(r)
            ctx.addPath(outside)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(CGColor.white); ctx.setLineWidth(1.5); ctx.stroke(r)
            // griglia dei terzi
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.4).cgColor); ctx.setLineWidth(0.5)
            for i in 1...2 {
                let x = r.minX + r.width * CGFloat(i) / 3, y = r.minY + r.height * CGFloat(i) / 3
                ctx.move(to: CGPoint(x: x, y: r.minY)); ctx.addLine(to: CGPoint(x: x, y: r.maxY))
                ctx.move(to: CGPoint(x: r.minX, y: y)); ctx.addLine(to: CGPoint(x: r.maxX, y: y))
            }
            ctx.strokePath()
            ctx.restoreGState()
        }

        drawTransformCage(ctx)

        if tool == .text, let l = doc.activeLayer, l.kind == .text {
            let r = l.frame.applying(viewTransform)
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(r)
            if tool == .text {
                for h in handleRects(for: r) {
                    ctx.setFillColor(CGColor.white); ctx.fill(h)
                    ctx.setStrokeColor(CGColor.black); ctx.stroke(h)
                }
            }
            ctx.restoreGState()
        }

        if tool == .polyLasso, !polyPoints.isEmpty {
            let p = CGMutablePath()
            p.addLines(between: polyPoints.map { docToView($0) } + (mouseDoc.map { [docToView($0)] } ?? []))
            dashed(ctx, p)
            let f = docToView(polyPoints[0])
            ctx.saveGState()
            ctx.setFillColor(CGColor.white); ctx.setStrokeColor(CGColor.black)
            ctx.fillEllipse(in: CGRect(x: f.x - 4, y: f.y - 4, width: 8, height: 8))
            ctx.strokeEllipse(in: CGRect(x: f.x - 4, y: f.y - 4, width: 8, height: 8))
            ctx.restoreGState()
        }

        for w in cornerWidgets() {
            let c = docToView(w.pos)
            let r = CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)
            ctx.saveGState()
            ctx.setFillColor(CGColor.white); ctx.fillEllipse(in: r)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor); ctx.setLineWidth(1.5); ctx.strokeEllipse(in: r)
            ctx.setFillColor(NSColor.controlAccentColor.cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - 1.5, y: c.y - 1.5, width: 3, height: 3))
            ctx.restoreGState()
        }

        if tool.usesBrush, let m = mouseDoc, !panning {
            let c = docToView(m)
            let r = CGFloat(doc.brushSize) / 2 * zoom
            let circle = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            ctx.saveGState()
            ctx.setLineWidth(1)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.8).cgColor); ctx.strokeEllipse(in: circle.insetBy(dx: -1, dy: -1))
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor); ctx.strokeEllipse(in: circle)
            ctx.restoreGState()
        }
    }

    // MARK: Cursore

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    private var toolCursor: NSCursor {
        if spaceDown || doc.tool == .hand { return panning ? .closedHand : .openHand }
        switch doc.tool {
        case .move: return .arrow
        case .text: return .iBeam
        case .zoom, .eyedropper, .fill, .subject: return .pointingHand
        default: return .crosshair
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        cursor(at: convert(event.locationInWindow, from: nil)).set()
    }

    /// Cursore in base a cosa c'è sotto il mouse: maniglie, rotazione, testo, pallini degli angoli…
    private func cursor(at vp: CGPoint) -> NSCursor {
        if spaceDown || doc.tool == .hand { return panning ? .closedHand : .openHand }
        let dp = viewToDoc(vp)
        switch doc.tool {
        case .move:
            if let w = hoverCornerWidget(vp) { _ = w; return .pointingHand }
            if let cage = hoverCage() {
                let vq = cage.applying(viewTransform)
                let pts = cageHandlePoints(vq)
                if let h = pts.firstIndex(where: { hypot($0.x - vp.x, $0.y - vp.y) <= 8 }) { return Cursors.forHandle(h) }
                let path = CGMutablePath()
                path.addLines(between: [vq.bl, vq.br, vq.tr, vq.tl]); path.closeSubpath()
                if path.contains(vp) { return Cursors.move }
                if [vq.bl, vq.br, vq.tr, vq.tl].contains(where: { hypot($0.x - vp.x, $0.y - vp.y) <= 28 }) { return Cursors.rotate }
            }
            return .arrow
        case .text:
            if let l = doc.activeLayer, l.kind == .text {
                let r = l.frame.applying(viewTransform)
                if let h = textHandleIndex(r, vp) { return Cursors.forHandle(textToCageIndex(h)) }
            }
            return .iBeam
        case .shape:
            return hoverCornerWidget(vp) != nil ? .pointingHand : .crosshair
        default:
            _ = dp
            return toolCursor
        }
    }

    override func mouseMoved(with e: NSEvent) {
        cursor(at: loc(e)).set()
        let dp = viewToDoc(loc(e))
        mouseDoc = dp
        doc.status.cursor = dp
        if doc.tool.usesBrush || (doc.tool == .polyLasso && !polyPoints.isEmpty) { needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        mouseDoc = nil
        doc.status.cursor = nil
        needsDisplay = true
    }

    // MARK: Mouse

    private func modeFor(_ e: NSEvent) -> SelectionMode {
        let f = e.modifierFlags
        if f.contains(.shift) && f.contains(.option) { return .intersect }
        if f.contains(.shift) { return .add }
        if f.contains(.option) { return .subtract }
        return doc.selectionMode
    }

    override func mouseDown(with e: NSEvent) {
        if doc.tool != .text { endTextEditing() }
        window?.makeFirstResponder(self)
        WebAssistantModel.shared.targetDoc = doc
        guard !doc.isEmpty else { return }
        let vp = loc(e), dp = viewToDoc(vp)
        dragStartView = vp
        dragStartDoc = dp
        dragCurrentDoc = dp
        isDragging = true
        if spaceDown || doc.tool == .hand {
            panning = true
            NSCursor.closedHand.set()
            return
        }
        dragMode = modeFor(e)

        if doc.tool == .move, transformMouseDown(vp: vp, dp: dp, event: e) {
            needsDisplay = true
            return
        }

        switch doc.tool {
        case .zoom:
            setZoom(e.modifierFlags.contains(.option) ? zoom / 1.5 : zoom * 1.5, around: vp)
            isDragging = false
        case .move:
            guard let l = doc.requireActive() else { isDragging = false; return }
            movingLayerID = l.id
            layerStartOffset = l.offset
            moveStarts = [:]
            for id in doc.arrangedIDs {
                if let x = doc.layers.first(where: { $0.id == id }), !x.locked { moveStarts[id] = x.offset }
            }
            doc.checkpoint("Sposta livello")
            doc.isInteracting = true
        case .lasso:
            lassoPoints = [dp]
        case .polyLasso:
            isDragging = false
            polyClick(vp: vp, dp: dp, event: e)
        case .shape:
            if let w = cornerWidgets().first(where: { hypot(docToView($0.pos).x - vp.x, docToView($0.pos).y - vp.y) <= 7 }),
               let id = doc.activeLayerID {
                doc.checkpoint("Angoli arrotondati")
                cornerDrag = (id, w.i, e.modifierFlags.contains(.option))
            }
        case .subject:
            doc.selectSubject(at: dp, mode: dragMode)
            isDragging = false
        case .brush where doc.editingMask && doc.activeLayer?.mask != nil, .eraser where doc.editingMask && doc.activeLayer?.mask != nil:
            // Maschera selezionata: pennello e gomma lavorano sulla maschera.
            guard doc.requireActive() != nil else { isDragging = false; return }
            stroke = StrokeSession(canvas: doc.canvasSize, size: doc.brushSize, hardness: doc.brushHardness, color: .black)
            doc.isInteracting = true
            stroke?.dab(at: dp)
            pushStroke()
        case .maskBrush:
            guard doc.requireActive() != nil else { isDragging = false; return }
            stroke = StrokeSession(canvas: doc.canvasSize, size: doc.brushSize, hardness: doc.brushHardness, color: .black)
            doc.isInteracting = true
            stroke?.dab(at: dp)
            pushStroke()
        case .brush, .eraser:
            guard doc.requireActive(raster: true) != nil else { isDragging = false; return }
            stroke = StrokeSession(canvas: doc.canvasSize, size: doc.brushSize, hardness: doc.brushHardness,
                                   color: doc.tool == .eraser ? .black : doc.fgColor)
            doc.isInteracting = true
            stroke?.dab(at: dp)
            pushStroke()
        case .fill:
            doc.bucketFill(at: dp, color: e.modifierFlags.contains(.option) ? doc.bgColor : doc.fgColor)
            isDragging = false
        case .eyedropper:
            doc.pickColor(at: dp, background: e.modifierFlags.contains(.option))
        case .text:
            textMouseDown(vp: vp, dp: dp, event: e)
        case .crop:
            doc.cropRect = nil
        case .marquee, .ellipse, .gradient, .hand:
            break
        }
        needsDisplay = true
    }

    override func mouseDragged(with e: NSEvent) {
        guard isDragging else { return }
        let vp = loc(e), dp = viewToDoc(vp)
        if panning {
            origin.x += vp.x - dragStartView.x
            origin.y += vp.y - dragStartView.y
            dragStartView = vp
            needsDisplay = true
            layoutTextEditor()
            return
        }
        dragCurrentDoc = dp
        mouseDoc = dp
        doc.status.cursor = dp
        switch doc.tool {
        case .move:
            if tsession != nil {
                transformMouseDragged(dp: dp, event: e)
            } else if movingLayerID != nil {
                let dx = (dp.x - dragStartDoc.x).rounded(), dy = (dp.y - dragStartDoc.y).rounded()
                var d: [UUID: CGPoint] = [:]
                for id in moveStarts.keys { d[id] = CGPoint(x: dx, y: dy) }
                doc.setMovePreview(d)
            }
        case .lasso:
            lassoPoints.append(dp)
        case .shape:
            if cornerDrag != nil { dragCorner(to: dp) }
        case .brush, .eraser, .maskBrush:
            stroke?.line(to: dp)
            pushStroke()
        case .eyedropper:
            doc.pickColor(at: dp, background: e.modifierFlags.contains(.option))
        case .text:
            textMouseDragged(dp: dp)
        case .crop:
            let r = CGRect(x: min(dragStartDoc.x, dp.x), y: min(dragStartDoc.y, dp.y),
                           width: abs(dp.x - dragStartDoc.x), height: abs(dp.y - dragStartDoc.y))
            doc.cropRect = r.intersection(doc.canvasRect)
        default:
            break
        }
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        defer {
            isDragging = false
            panning = false
            movingLayerID = nil
            doc.isInteracting = false
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
        guard isDragging else { return }
        if panning { return }
        let a = dragStartDoc, b = dragCurrentDoc
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)).integral

        switch doc.tool {
        case .marquee, .ellipse:
            if r.width < 2 || r.height < 2 {
                if dragMode == .replace { doc.deselect() }
            } else {
                let path = doc.tool == .marquee ? CGPath(rect: r, transform: nil) : CGPath(ellipseIn: r, transform: nil)
                doc.selectPath(path, mode: dragMode)
            }
        case .shape:
            if cornerDrag != nil {
                cornerDrag = nil
            } else {
                finishShape(from: a, to: b, event: e)
            }
        case .lasso:
            if lassoPoints.count > 2 {
                let p = CGMutablePath()
                p.addLines(between: lassoPoints)
                p.closeSubpath()
                doc.selectPath(p, mode: dragMode)
            } else if dragMode == .replace {
                doc.deselect()
            }
            lassoPoints = []
        case .move:
            if movingLayerID != nil { doc.commitMovePreview() }
            if tsession != nil {
                tsession?.drag = .none
                if let q = tsession?.quad { tsession?.startQuad = q }
            }
        case .maskBrush:
            doc.commitMaskStroke()
            stroke = nil
        case .brush where doc.maskOverride != nil, .eraser where doc.maskOverride != nil:
            doc.commitMaskStroke()
            stroke = nil
        case .brush, .eraser:
            doc.commitStroke(name: doc.tool == .brush ? "Pennello" : "Gomma")
            stroke = nil
        case .gradient:
            if hypot(b.x - a.x, b.y - a.y) > 2 { doc.applyGradient(from: a, to: b) }
        case .text:
            textMouseUp(rect: r)
        case .crop:
            if let cr = doc.cropRect, cr.width < 4 || cr.height < 4 { doc.cropRect = nil }
        default:
            break
        }
    }

    private func pushStroke() {
        guard let img = stroke?.ciImage() else { return }
        if doc.tool == .maskBrush {
            doc.updateMaskStroke(buffer: img, reveal: doc.maskPaintReveal, opacity: doc.brushOpacity)
        } else if doc.editingMask && doc.activeLayer?.mask != nil {
            // Pennello: colore di primo piano chiaro = mostra, scuro = nasconde. Gomma: mostra.
            let fg = doc.fgColor
            let light = (fg.r * 0.3 + fg.g * 0.59 + fg.b * 0.11) > 0.5
            doc.updateMaskStroke(buffer: img, reveal: doc.tool == .eraser ? true : light, opacity: doc.brushOpacity)
        } else {
            doc.updateStroke(buffer: img, eraser: doc.tool == .eraser, opacity: doc.brushOpacity)
        }
        needsDisplay = true
    }

    // MARK: Rotella, pinch, tastiera

    override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.command) || e.modifierFlags.contains(.option) {
            let delta = e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 10)
            setZoom(zoom * pow(1.01, delta), around: loc(e))
        } else {
            origin.x += e.scrollingDeltaX
            origin.y -= e.scrollingDeltaY
            needsDisplay = true
            layoutTextEditor()
        }
    }

    override func magnify(with e: NSEvent) {
        setZoom(zoom * (1 + e.magnification), around: loc(e))
    }

    override func keyDown(with e: NSEvent) {
        if e.keyCode == 49 { // spazio
            if !spaceDown { spaceDown = true; NSCursor.openHand.set() }
            return
        }
        let mods = e.modifierFlags.intersection([.command, .control])
        if mods.isEmpty, let ch = e.charactersIgnoringModifiers?.lowercased().first {
            switch ch {
            case "[": doc.brushSize = max(1, (doc.brushSize * 0.85).rounded()); needsDisplay = true; return
            case "]": doc.brushSize = min(1500, (doc.brushSize * 1.18 + 1).rounded()); needsDisplay = true; return
            case "x":
                if doc.tool == .maskBrush { doc.maskPaintReveal.toggle() } else { doc.swapColors() }
                return
            case "d": doc.resetColors(); return
            default:
                if let t = Tool.allCases.first(where: { $0.shortcut == ch }) {
                    doc.tool = t
                    window?.invalidateCursorRects(for: self)
                    needsDisplay = true
                    return
                }
            }
        }
        let step: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
        switch e.keyCode {
        case 36, 76: // invio
            if !polyPoints.isEmpty { finishPoly(); return }
            if tsession != nil { commitTransform() }
            if doc.tool == .crop { doc.applyCrop() }
        case 53: // esc
            polyPoints = []
            if tsession != nil { cancelTransform() }
            doc.cropRect = nil
            lassoPoints = []
            needsDisplay = true
        case 51, 117: // canc
            if !polyPoints.isEmpty { polyPoints.removeLast(); needsDisplay = true; return }
            doc.clearSelectionContent()
        case 123: nudge(-step, 0)
        case 124: nudge(step, 0)
        case 125: nudge(0, -step)
        case 126: nudge(0, step)
        default:
            super.keyDown(with: e)
        }
    }

    override func keyUp(with e: NSEvent) {
        if e.keyCode == 49 {
            spaceDown = false
            window?.invalidateCursorRects(for: self)
            toolCursor.set()
        } else {
            super.keyUp(with: e)
        }
    }
}

// MARK: - Testo sulla tela (come Photoshop)

/// Campo di testo trasparente posato sopra la tela durante la modifica.
final class CanvasTextView: NSTextView {
    var onCancel: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

extension CanvasNSView: NSTextViewDelegate {

    /// Maniglie: 0 basso-sx, 1 basso, 2 basso-dx, 3 dx, 4 alto-dx, 5 alto, 6 alto-sx, 7 sx (coordinate vista).
    fileprivate func handleRects(for r: CGRect) -> [CGRect] {
        let pts = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                   CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY),
                   CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]
        return pts.map { CGRect(x: $0.x - 4, y: $0.y - 4, width: 8, height: 8) }
    }

    fileprivate func textMouseDown(vp: CGPoint, dp: CGPoint, event: NSEvent) {
        let wasEditing = textEditor != nil
        // Maniglie del testo attivo → ridimensiona il riquadro
        if let l = doc.activeLayer, l.kind == .text, !l.locked {
            let r = l.frame.applying(viewTransform)
            if let h = handleRects(for: r).firstIndex(where: { $0.insetBy(dx: -3, dy: -3).contains(vp) }) {
                endTextEditing()
                doc.checkpoint("Ridimensiona testo")
                textDrag = .resize(handle: h, start: l.frame, id: l.id)
                return
            }
        }
        // Clic su un testo esistente → modifica
        if let l = doc.layers.reversed().first(where: { $0.kind == .text && $0.visible && $0.frame.contains(dp) }) {
            isDragging = false
            textDrag = .none
            if l.locked { doc.alert("Il livello «\(l.name)» è bloccato."); return }
            doc.activeLayerID = l.id
            beginTextEditing(l.id, selectAll: false)
            return
        }
        endTextEditing()
        if wasEditing {
            // Come in Photoshop: il clic fuori conferma il testo, senza crearne uno nuovo.
            isDragging = false
            textDrag = .none
            return
        }
        textDrag = .create
    }

    fileprivate func textMouseDragged(dp: CGPoint) {
        guard case let .resize(h, start, id) = textDrag else { return }
        let dx = dp.x - dragStartDoc.x, dy = dp.y - dragStartDoc.y
        var minX = start.minX, maxX = start.maxX, minY = start.minY, maxY = start.maxY
        if [0, 6, 7].contains(h) { minX = min(start.minX + dx, maxX - 10) }
        if [2, 3, 4].contains(h) { maxX = max(start.maxX + dx, minX + 10) }
        if [0, 1, 2].contains(h) { minY = min(start.minY + dy, maxY - 10) }
        if [4, 5, 6].contains(h) { maxY = max(start.maxY + dy, minY + 10) }
        doc.resizeTextBox(id, to: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
    }

    fileprivate func textMouseUp(rect r: CGRect) {
        defer { textDrag = .none }
        switch textDrag {
        case .create:
            if r.width > 12 && r.height > 12 {
                doc.addTextBox(rect: r)
            } else {
                doc.addTextLayer(at: dragStartDoc)
            }
            if let id = doc.activeLayerID { beginTextEditing(id, selectAll: true) }
        case .resize(_, _, let id):
            if doc.activeLayerID == id, doc.tool == .text { beginTextEditing(id, selectAll: false) }
        case .none:
            break
        }
    }

    func beginTextEditing(_ id: UUID, selectAll: Bool) {
        if editingID != id { endTextEditing() }
        guard let l = doc.layers.first(where: { $0.id == id }), let t = l.text else { return }
        editingID = id
        doc.editingTextLayerID = id
        let tv = textEditor ?? CanvasTextView(frame: .zero)
        tv.isRichText = false
        tv.importsGraphics = false
        tv.drawsBackground = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.delegate = self
        tv.insertionPointColor = .controlAccentColor
        tv.onCancel = { [weak self] in self?.endTextEditing() }
        tv.string = t.text
        textEditor = tv
        if tv.superview == nil { addSubview(tv) }
        applyEditorStyle(t)
        var styleOnly = t
        styleOnly.text = ""
        appliedStyle = styleOnly
        layoutTextEditor()
        window?.makeFirstResponder(tv)
        if selectAll { tv.selectAll(nil) } else { tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0)) }
        needsDisplay = true
    }

    private func applyEditorStyle(_ t: TextProps) {
        guard let tv = textEditor else { return }
        let attrs = TextRenderer.attributes(t, scale: zoom)
        tv.typingAttributes = attrs
        let sel = tv.selectedRanges
        tv.textStorage?.setAttributes(attrs, range: NSRange(location: 0, length: (tv.string as NSString).length))
        tv.selectedRanges = sel
        if let p = attrs[.paragraphStyle] as? NSParagraphStyle { tv.defaultParagraphStyle = p }
    }

    /// Posiziona il campo di testo sopra il livello, con lo zoom attuale.
    func layoutTextEditor() {
        guard let tv = textEditor, let id = editingID,
              let l = doc.layers.first(where: { $0.id == id }), let t = l.text else { return }
        if t.isBox {
            let r = l.frame.applying(viewTransform)
            tv.isHorizontallyResizable = false
            tv.isVerticallyResizable = false
            tv.textContainer?.widthTracksTextView = true
            tv.textContainer?.heightTracksTextView = true
            tv.frame = r
        } else {
            let pad = TextRenderer.pad(t) * zoom
            let top = l.frame.maxY * zoom + origin.y - pad
            tv.isHorizontallyResizable = true
            tv.isVerticallyResizable = true
            tv.textContainer?.widthTracksTextView = false
            tv.textContainer?.heightTracksTextView = false
            tv.textContainer?.containerSize = CGSize(width: 100_000, height: 100_000)
            tv.layoutManager?.ensureLayout(for: tv.textContainer!)
            let used = tv.layoutManager?.usedRect(for: tv.textContainer!) ?? .zero
            let w = max(ceil(used.width) + 4, CGFloat(t.fontSize) * zoom * 0.6)
            let h = max(ceil(used.height), CGFloat(t.fontSize) * zoom * 1.2)
            var x = l.frame.minX * zoom + origin.x + pad
            switch t.align {
            case .center: x = l.frame.midX * zoom + origin.x - w / 2
            case .right: x = l.frame.maxX * zoom + origin.x - pad - w
            default: break
            }
            tv.frame = CGRect(x: x, y: top - h, width: w, height: h)
        }
    }

    /// Chiamata quando il documento cambia (es. font o allineamento dalla barra delle opzioni).
    func syncTextEditor() {
        guard let tv = textEditor, let id = editingID else { return }
        guard doc.tool == .text, let l = doc.layers.first(where: { $0.id == id }), let t = l.text else {
            endTextEditing()
            return
        }
        if tv.string != t.text, window?.firstResponder !== tv, pendingTextWork == nil { tv.string = t.text }
        // Riapplica lo stile solo se è cambiato qualcosa oltre al testo (font, colore, allineamento…).
        var styleOnly = t
        styleOnly.text = ""
        if styleOnly != appliedStyle {
            applyEditorStyle(t)
            appliedStyle = styleOnly
        }
        layoutTextEditor()
    }

    /// Mentre scrivi il testo si vede subito nel campo sulla tela; il livello viene aggiornato
    /// solo dopo una breve pausa, così la scrittura resta fluida.
    func textDidChange(_ notification: Notification) {
        guard textEditor != nil, editingID != nil else { return }
        layoutTextEditor()
        pendingTextWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.flushPendingText() }
        }
        pendingTextWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func flushPendingText() {
        pendingTextWork?.cancel()
        pendingTextWork = nil
        guard let tv = textEditor, let id = editingID else { return }
        doc.setText(id, tv.string)
    }

    func endTextEditing() {
        guard let tv = textEditor else { return }
        flushPendingText()
        appliedStyle = nil
        let id = editingID
        textEditor = nil
        editingID = nil
        tv.delegate = nil
        tv.removeFromSuperview()
        doc.editingTextLayerID = nil
        if let id, let l = doc.layers.first(where: { $0.id == id }),
           (l.text?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Come in Photoshop: un testo lasciato vuoto viene eliminato.
            if let i = doc.layerIndex(id), doc.layers.count > 1 {
                doc.layers.remove(at: i)
                doc.activeLayerID = doc.layers[max(0, i - 1)].id
            }
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }
}

// MARK: - Gabbia di trasformazione (come Photoshop)

extension CanvasNSView {

    private static let cornerSigns: [CGPoint] = [CGPoint(x: -1, y: -1), CGPoint(x: 1, y: -1), CGPoint(x: 1, y: 1), CGPoint(x: -1, y: 1)]
    private static let edgeSigns: [CGPoint] = [CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: -1, y: 0)]

    /// Punti delle maniglie: 0-3 angoli (bs, bd, ad, as), 4-7 lati (basso, destra, alto, sinistra).
    fileprivate func handlePoints(_ q: Quad) -> [CGPoint] {
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        return [q.bl, q.br, q.tr, q.tl, mid(q.bl, q.br), mid(q.br, q.tr), mid(q.tr, q.tl), mid(q.tl, q.bl)]
    }

    /// Gabbia mostrata con lo strumento Sposta: quella della sessione o i limiti del livello attivo.
    fileprivate var visibleCage: (quad: Quad, id: UUID, source: CGRect)? {
        if let t = tsession { return (t.quad, t.id, t.source) }
        guard doc.tool == .move, let l = doc.activeLayer, !l.locked else { return nil }
        if l.kind == .shape, let s = l.shape {
            let d = doc.movePreview[l.id] ?? .zero
            return (ShapeRenderer.quad(s).applying(CGAffineTransform(translationX: d.x, y: d.y)), l.id, s.rect)
        }
        guard let b = doc.contentBounds(l) else { return nil }
        return (Quad(rect: b), l.id, b)
    }

    fileprivate func drawTransformCage(_ ctx: CGContext) {
        guard let cage = visibleCage else { return }
        let q = cage.quad.applying(viewTransform)
        let path = CGMutablePath()
        path.addLines(between: [q.bl, q.br, q.tr, q.tl])
        path.closeSubpath()
        ctx.saveGState()
        ctx.setLineWidth(1)
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.addPath(path)
        ctx.strokePath()
        for p in handlePoints(q) {
            let r = CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)
            ctx.setFillColor(CGColor.white); ctx.fill(r)
            ctx.setStrokeColor(CGColor.black); ctx.stroke(r)
        }
        if tsession != nil {
            let c = q.center
            ctx.setStrokeColor(CGColor.white)
            ctx.strokeEllipse(in: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8))
        }
        ctx.restoreGState()
    }

    /// true se il clic è stato gestito dalla gabbia.
    fileprivate func transformMouseDown(vp: CGPoint, dp: CGPoint, event: NSEvent) -> Bool {
        guard let cage = visibleCage else { return false }
        let vq = cage.quad.applying(viewTransform)
        let pts = handlePoints(vq)
        if let h = pts.firstIndex(where: { hypot($0.x - vp.x, $0.y - vp.y) <= 8 }) {
            beginTransform(handle: h, at: dp)
            return true
        }
        let path = CGMutablePath()
        path.addLines(between: [vq.bl, vq.br, vq.tr, vq.tl]); path.closeSubpath()
        let inside = path.contains(vp)
        let nearCorner = [vq.bl, vq.br, vq.tr, vq.tl].contains { hypot($0.x - vp.x, $0.y - vp.y) <= 28 }
        if !inside && nearCorner {
            beginTransform(handle: nil, at: dp, rotate: true)
            return true
        }
        if tsession != nil {
            if inside {
                if let q = tsession?.quad { tsession?.startQuad = q }
                tsession?.drag = .move
                return true
            }
            // Clic lontano dalla gabbia: conferma la trasformazione.
            commitTransform()
            isDragging = false
            return true
        }
        return false
    }

    func beginTransform(handle: Int?, at dp: CGPoint?, rotate: Bool = false) {
        if tsession == nil {
            guard var l = doc.requireActive() else { doc.transformActive = false; return }
            if doc.tool != .move { doc.tool = .move }
            if l.kind == .shape, let s = l.shape, doc.transformMode == .free {
                let q = ShapeRenderer.quad(s)
                tsession = TSession(id: l.id, source: s.rect, quad: q, startQuad: q, isShape: true)
            } else {
                if l.kind == .shape {
                    // Prospettiva e distorsione lavorano sui pixel.
                    doc.rasterizeShape(l.id)
                    if let r = doc.layers.first(where: { $0.id == l.id }) { l = r }
                }
                guard let b = doc.contentBounds(l) else { doc.alert("Il livello è vuoto."); doc.transformActive = false; return }
                tsession = TSession(id: l.id, source: b, quad: Quad(rect: b), startQuad: Quad(rect: b))
            }
            doc.transformActive = true
        }
        if let q = tsession?.quad { tsession?.startQuad = q }
        if rotate, let dp {
            let c = tsession!.quad.center
            tsession?.drag = .rotate(startAngle: atan2(dp.y - c.y, dp.x - c.x))
        } else if let h = handle {
            tsession?.drag = .handle(h)
        } else {
            tsession?.drag = .none
        }
        needsDisplay = true
    }

    private func params(_ q: Quad) -> (c: CGPoint, w: CGFloat, h: CGFloat, a: CGFloat) {
        (q.center, hypot(q.br.x - q.bl.x, q.br.y - q.bl.y), hypot(q.tl.x - q.bl.x, q.tl.y - q.bl.y),
         atan2(q.br.y - q.bl.y, q.br.x - q.bl.x))
    }

    private func rot(_ p: CGPoint, _ a: CGFloat) -> CGPoint {
        CGPoint(x: p.x * cos(a) - p.y * sin(a), y: p.x * sin(a) + p.y * cos(a))
    }

    private func quad(c: CGPoint, w: CGFloat, h: CGFloat, a: CGFloat) -> Quad {
        var q = Quad(rect: .zero)
        q.corners = Self.cornerSigns.map { s in
            let p = rot(CGPoint(x: s.x * w / 2, y: s.y * h / 2), a)
            return CGPoint(x: c.x + p.x, y: c.y + p.y)
        }
        return q
    }

    fileprivate func transformMouseDragged(dp: CGPoint, event e: NSEvent) {
        guard var t = tsession else { return }
        doc.isInteracting = true
        let q0 = t.startQuad
        let dx = dp.x - dragStartDoc.x, dy = dp.y - dragStartDoc.y
        let shift = e.modifierFlags.contains(.shift)
        let alt = e.modifierFlags.contains(.option)
        let mode: TransformMode = t.isShape ? .free : (e.modifierFlags.contains(.command) ? .distort : doc.transformMode)

        switch t.drag {
        case .none:
            return
        case .move:
            t.quad = q0.applying(CGAffineTransform(translationX: dx.rounded(), y: dy.rounded()))
        case .rotate(let startAngle):
            let p = params(q0)
            var da = atan2(dp.y - p.c.y, dp.x - p.c.x) - startAngle
            if shift { da = (da / (.pi / 12)).rounded() * (.pi / 12) }
            t.quad = quad(c: p.c, w: p.w, h: p.h, a: p.a + da)
        case .handle(let h):
            if mode == .free {
                let p = params(q0)
                let s = h < 4 ? Self.cornerSigns[h] : Self.edgeSigns[h - 4]
                let m = rot(CGPoint(x: dp.x - p.c.x, y: dp.y - p.c.y), -p.a)
                var w = p.w, hh = p.h
                var cl = CGPoint.zero
                if alt {
                    if s.x != 0 { w = max(2, 2 * abs(m.x)) }
                    if s.y != 0 { hh = max(2, 2 * abs(m.y)) }
                } else {
                    let o = CGPoint(x: -s.x * p.w / 2, y: -s.y * p.h / 2)
                    if s.x != 0 { w = max(2, s.x * (m.x - o.x)) }
                    if s.y != 0 { hh = max(2, s.y * (m.y - o.y)) }
                }
                // Angoli: proporzionale (come Photoshop); con Maiuscole libero.
                if h < 4 && !shift && p.w > 0 && p.h > 0 {
                    let f = max(w / p.w, hh / p.h)
                    w = p.w * f; hh = p.h * f
                }
                if !alt {
                    let o = CGPoint(x: -s.x * p.w / 2, y: -s.y * p.h / 2)
                    cl = CGPoint(x: s.x != 0 ? o.x + s.x * w / 2 : 0, y: s.y != 0 ? o.y + s.y * hh / 2 : 0)
                }
                let off = rot(cl, p.a)
                t.quad = quad(c: CGPoint(x: p.c.x + off.x, y: p.c.y + off.y), w: w, h: hh, a: p.a)
            } else {
                var c = q0.corners
                if h < 4 {
                    if mode == .perspective {
                        // Il vertice "gemello" si muove in modo simmetrico.
                        if abs(dx) >= abs(dy) {
                            let twin = [1, 0, 3, 2][h]
                            c[h].x += dx; c[twin].x -= dx
                        } else {
                            let twin = [3, 2, 1, 0][h]
                            c[h].y += dy; c[twin].y -= dy
                        }
                    } else {
                        c[h].x += dx; c[h].y += dy
                    }
                } else {
                    let pairs = [[0, 1], [1, 2], [2, 3], [3, 0]][h - 4]
                    for i in pairs { c[i].x += dx; c[i].y += dy }
                }
                t.quad.corners = c
            }
        }
        tsession = t
        if t.isShape {
            doc.previewShapeTransform(t.id, quad: t.quad)
        } else {
            doc.previewTransform(t.id, source: t.source, quad: t.quad)
        }
        needsDisplay = true
    }

    func commitTransform() {
        guard let t = tsession else { doc.transformActive = false; return }
        tsession = nil
        if t.isShape {
            doc.commitShapeTransform(t.id, quad: t.quad)
        } else {
            doc.commitTransform(t.id, source: t.source, quad: t.quad)
        }
        needsDisplay = true
    }

    func cancelTransform() {
        tsession = nil
        doc.cancelTransform()
        needsDisplay = true
    }

    /// Chiamata quando il documento cambia (cambio strumento, comandi dal menu).
    func syncTransform() {
        if tsession != nil && doc.tool != .move { commitTransform() }
        if tsession == nil && doc.transformActive && doc.tool == .move { beginTransform(handle: nil, at: nil) }
        if let t = tsession, doc.activeLayerID != t.id { commitTransform() }
    }

    fileprivate func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        if var t = tsession {
            t.quad = t.quad.applying(CGAffineTransform(translationX: dx, y: dy))
            t.startQuad = t.quad
            tsession = t
            if t.isShape { doc.previewShapeTransform(t.id, quad: t.quad) } else { doc.previewTransform(t.id, source: t.source, quad: t.quad) }
            needsDisplay = true
            return
        }
        guard doc.tool == .move else { return }
        let ids = doc.arrangedIDs
        guard !ids.isEmpty else { return }
        doc.checkpoint("Sposta", coalesce: "nudge")
        for id in ids where doc.layers.first(where: { $0.id == id })?.locked == false {
            doc.moveLayer(id, dx: dx, dy: dy)
        }
    }
}

// MARK: - Lazo poligonale, forme e angoli arrotondati

extension CanvasNSView {

    fileprivate func polyClick(vp: CGPoint, dp: CGPoint, event e: NSEvent) {
        if polyPoints.isEmpty {
            polyMode = modeFor(e)
            polyPoints = [dp]
        } else if e.clickCount >= 2 {
            finishPoly()
            return
        } else if polyPoints.count >= 3, hypot(docToView(polyPoints[0]).x - vp.x, docToView(polyPoints[0]).y - vp.y) <= 8 {
            finishPoly()
            return
        } else {
            var p = dp
            // Maiuscole: lati a 45°
            if e.modifierFlags.contains(.shift), let last = polyPoints.last {
                let a = (atan2(dp.y - last.y, dp.x - last.x) / (.pi / 4)).rounded() * (.pi / 4)
                let d = hypot(dp.x - last.x, dp.y - last.y)
                p = CGPoint(x: last.x + cos(a) * d, y: last.y + sin(a) * d)
            }
            polyPoints.append(p)
        }
        needsDisplay = true
    }

    fileprivate func finishPoly() {
        defer { polyPoints = []; needsDisplay = true }
        guard polyPoints.count >= 3 else { return }
        let p = CGMutablePath()
        p.addLines(between: polyPoints)
        p.closeSubpath()
        doc.selectPath(p, mode: polyMode)
    }

    /// Forma che si sta disegnando (⇧ proporzioni uguali / linee a 45°, ⌥ dal centro).
    fileprivate func draftShape(from a: CGPoint, to b: CGPoint, flags: NSEvent.ModifierFlags) -> ShapeProps {
        var s = doc.shapeDraft
        s.rotation = 0
        if s.kind == .line {
            var e = b
            if flags.contains(.shift) {
                let ang = (atan2(b.y - a.y, b.x - a.x) / (.pi / 4)).rounded() * (.pi / 4)
                let d = hypot(b.x - a.x, b.y - a.y)
                e = CGPoint(x: a.x + cos(ang) * d, y: a.y + sin(ang) * d)
            }
            s.x = Double(a.x); s.y = Double(a.y); s.width = Double(e.x - a.x); s.height = Double(e.y - a.y)
            s.strokeEnabled = true
            return s
        }
        var dx = b.x - a.x, dy = b.y - a.y
        if flags.contains(.shift) {
            let m = max(abs(dx), abs(dy))
            dx = dx < 0 ? -m : m; dy = dy < 0 ? -m : m
        }
        let r: CGRect = flags.contains(.option)
            ? CGRect(x: a.x - abs(dx), y: a.y - abs(dy), width: abs(dx) * 2, height: abs(dy) * 2)
            : CGRect(x: min(a.x, a.x + dx), y: min(a.y, a.y + dy), width: abs(dx), height: abs(dy))
        s.x = Double(r.minX); s.y = Double(r.minY); s.width = Double(max(1, r.width)); s.height = Double(max(1, r.height))
        return s
    }

    fileprivate func finishShape(from a: CGPoint, to b: CGPoint, event e: NSEvent) {
        let s = draftShape(from: a, to: b, flags: e.modifierFlags)
        guard abs(s.width) >= 3 || abs(s.height) >= 3 else { return }
        if s.kind == .line {
            doc.addShape(rect: .zero, lineFrom: CGPoint(x: s.x, y: s.y), to: CGPoint(x: s.x + s.width, y: s.y + s.height))
        } else {
            doc.addShape(rect: s.rect)
        }
    }

    /// Pallini degli angoli "live" (come Illustrator) della forma attiva.
    fileprivate func cornerWidgets() -> [(i: Int, v: CGPoint, b: CGPoint, sinHalf: CGFloat, pos: CGPoint)] {
        guard doc.tool == .shape || doc.tool == .move, tsession == nil,
              let l = doc.activeLayer, l.kind == .shape, !l.locked, let s = l.shape, s.kind.hasCorners,
              min(abs(s.width), abs(s.height)) * Double(zoom) >= 36 else { return [] }
        let t = ShapeRenderer.toDoc(s)
        let verts = ShapeRenderer.localVertices(s).map { $0.applying(t) }
        let n = verts.count
        let minD = 16 / zoom
        var out: [(Int, CGPoint, CGPoint, CGFloat, CGPoint)] = []
        for i in 0..<n {
            if s.kind == .star && i % 2 == 1 { continue }
            let v = verts[i], p = verts[(i - 1 + n) % n], nx = verts[(i + 1) % n]
            func norm(_ a: CGPoint) -> CGPoint { let l = max(hypot(a.x, a.y), 0.0001); return CGPoint(x: a.x / l, y: a.y / l) }
            let u1 = norm(CGPoint(x: p.x - v.x, y: p.y - v.y)), u2 = norm(CGPoint(x: nx.x - v.x, y: nx.y - v.y))
            let b = norm(CGPoint(x: u1.x + u2.x, y: u1.y + u2.y))
            let theta = acos(max(-1, min(1, u1.x * u2.x + u1.y * u2.y)))
            let sinHalf = max(0.05, sin(theta / 2))
            let r = ShapeRenderer.radius(s, vertex: i)
            let d = max(r / sinHalf, minD)
            out.append((i, v, b, sinHalf, CGPoint(x: v.x + b.x * d, y: v.y + b.y * d)))
        }
        return out.map { (i: $0.0, v: $0.1, b: $0.2, sinHalf: $0.3, pos: $0.4) }
    }

    fileprivate func dragCorner(to dp: CGPoint) {
        guard let cd = cornerDrag, let l = doc.layers.first(where: { $0.id == cd.id }), var s = l.shape,
              let w = cornerWidgets().first(where: { $0.i == cd.index }) else { return }
        let dist = (dp.x - w.v.x) * w.b.x + (dp.y - w.v.y) * w.b.y
        let minD = 16 / zoom
        var r = dist < minD * 0.8 ? 0 : Double(dist * w.sinHalf)
        r = min(r, min(abs(s.width), abs(s.height)) / 2)
        if s.kind == .rectangle && cd.alone {
            s.radii[cd.index] = r
        } else {
            s.radii = [r, r, r, r]
        }
        doc.setShape(cd.id, s)
        needsDisplay = true
    }
}

// MARK: - Aiuti per i cursori

extension CanvasNSView {
    fileprivate func hoverCage() -> Quad? { visibleCage?.quad }
    fileprivate func cageHandlePoints(_ q: Quad) -> [CGPoint] { handlePoints(q) }
    fileprivate func hoverCornerWidget(_ vp: CGPoint) -> Int? {
        cornerWidgets().first(where: { hypot(docToView($0.pos).x - vp.x, docToView($0.pos).y - vp.y) <= 7 })?.i
    }
    /// Maniglia del riquadro di testo sotto il mouse (ordine di handleRects).
    fileprivate func textHandleIndex(_ r: CGRect, _ vp: CGPoint) -> Int? {
        handleRects(for: r).firstIndex(where: { $0.insetBy(dx: -3, dy: -3).contains(vp) })
    }
    /// handleRects: 0 bs, 1 basso, 2 bd, 3 dx, 4 ad, 5 alto, 6 as, 7 sx → indici della gabbia.
    fileprivate func textToCageIndex(_ h: Int) -> Int { [0, 4, 1, 5, 2, 6, 3, 7][h] }
}
