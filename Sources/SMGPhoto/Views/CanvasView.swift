import SwiftUI
import AppKit
import Combine

struct CanvasRepresentable: NSViewRepresentable {
    @ObservedObject var doc: EditorDocument

    func makeNSView(context: Context) -> CanvasNSView { CanvasNSView(doc: doc) }

    func updateNSView(_ view: CanvasNSView, context: Context) {
        view.needsDisplay = true
        view.window?.invalidateCursorRects(for: view)
    }
}

/// Buffer di un tratto di pennello/gomma, grande quanto il quadro.
final class StrokeSession {
    let ctx: CGContext
    let radius: CGFloat
    private let gradient: CGGradient?
    private var last: CGPoint?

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

    init(doc: EditorDocument) {
        self.doc = doc
        super.init(frame: .zero)
        wantsLayer = true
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
    }

    private func setZoom(_ z: CGFloat, around vp: CGPoint) {
        let nz = min(64, max(0.02, z))
        let dp = viewToDoc(vp)
        zoom = nz
        origin = CGPoint(x: vp.x - dp.x * nz, y: vp.y - dp.y * nz)
        publishZoom()
        needsDisplay = true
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

        if let img = doc.compositeImage(preview: doc.isInteracting) {
            ctx.interpolationQuality = zoom >= 3 ? .none : .high
            ctx.draw(img, in: docRect)
        }

        drawSelection(ctx)
        drawToolOverlay(ctx, docRect: docRect)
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
            case .lasso where lassoPoints.count > 1:
                let p = CGMutablePath()
                p.addLines(between: lassoPoints.map { docToView($0) })
                dashed(ctx, p)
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

    override func resetCursorRects() { addCursorRect(bounds, cursor: toolCursor) }
    override func cursorUpdate(with event: NSEvent) { toolCursor.set() }

    override func mouseMoved(with e: NSEvent) {
        let dp = viewToDoc(loc(e))
        mouseDoc = dp
        doc.status.cursor = dp
        if doc.tool.usesBrush { needsDisplay = true }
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

        switch doc.tool {
        case .zoom:
            setZoom(e.modifierFlags.contains(.option) ? zoom / 1.5 : zoom * 1.5, around: vp)
            isDragging = false
        case .move:
            guard let l = doc.requireActive() else { isDragging = false; return }
            movingLayerID = l.id
            layerStartOffset = l.offset
            doc.checkpoint("Sposta livello")
            doc.isInteracting = true
        case .lasso:
            lassoPoints = [dp]
        case .subject:
            doc.selectSubject(at: dp, mode: dragMode)
            isDragging = false
        case .brush, .eraser:
            guard doc.requireActive(raster: true) != nil else { isDragging = false; return }
            stroke = StrokeSession(canvas: doc.canvasSize, size: doc.brushSize, hardness: doc.brushHardness,
                                   color: doc.tool == .eraser ? .black : doc.fgColor)
            doc.isInteracting = true
            stroke?.dab(at: dp)
            pushStroke()
        case .fill:
            doc.fillSelection(with: e.modifierFlags.contains(.option) ? doc.bgColor : doc.fgColor)
            isDragging = false
        case .eyedropper:
            doc.pickColor(at: dp, background: e.modifierFlags.contains(.option))
        case .text:
            doc.addTextLayer(at: dp)
            isDragging = false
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
            return
        }
        dragCurrentDoc = dp
        mouseDoc = dp
        doc.status.cursor = dp
        switch doc.tool {
        case .move:
            if let id = movingLayerID {
                let nx = (layerStartOffset.x + dp.x - dragStartDoc.x).rounded()
                let ny = (layerStartOffset.y + dp.y - dragStartDoc.y).rounded()
                doc.update(id) { $0.offset = CGPoint(x: nx, y: ny) }
            }
        case .lasso:
            lassoPoints.append(dp)
        case .brush, .eraser:
            stroke?.line(to: dp)
            pushStroke()
        case .eyedropper:
            doc.pickColor(at: dp, background: e.modifierFlags.contains(.option))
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
        case .brush, .eraser:
            doc.commitStroke(name: doc.tool == .brush ? "Pennello" : "Gomma")
            stroke = nil
        case .gradient:
            if hypot(b.x - a.x, b.y - a.y) > 2 { doc.applyGradient(from: a, to: b) }
        case .crop:
            if let cr = doc.cropRect, cr.width < 4 || cr.height < 4 { doc.cropRect = nil }
        default:
            break
        }
    }

    private func pushStroke() {
        guard let img = stroke?.image() else { return }
        doc.updateStroke(buffer: img, eraser: doc.tool == .eraser, opacity: doc.brushOpacity)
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
            case "x": doc.swapColors(); return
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
            if doc.tool == .crop { doc.applyCrop() }
        case 53: // esc
            doc.cropRect = nil
            lassoPoints = []
            needsDisplay = true
        case 51, 117: // canc
            doc.clearSelectionContent()
        case 123: if doc.tool == .move { doc.nudgeActive(dx: -step, dy: 0) }
        case 124: if doc.tool == .move { doc.nudgeActive(dx: step, dy: 0) }
        case 125: if doc.tool == .move { doc.nudgeActive(dx: 0, dy: -step) }
        case 126: if doc.tool == .move { doc.nudgeActive(dx: 0, dy: step) }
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
