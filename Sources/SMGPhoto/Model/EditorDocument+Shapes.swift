import Foundation
import CoreGraphics
import CoreImage

/// Forme vettoriali e lazo poligonale.
extension EditorDocument {

    var activeShape: ShapeProps? { activeLayer?.kind == .shape ? activeLayer?.shape : nil }

    /// Nuova forma nel rettangolo indicato (per la linea: da `start` a `end`).
    func addShape(rect: CGRect, lineFrom start: CGPoint? = nil, to end: CGPoint? = nil) {
        guard !isEmpty else { return }
        var s = shapeDraft
        if s.kind == .line, let a = start, let b = end {
            s.x = Double(a.x); s.y = Double(a.y)
            s.width = Double(b.x - a.x); s.height = Double(b.y - a.y)
            if !s.strokeEnabled { s.strokeEnabled = true }
        } else {
            let r = rect.standardized
            s.x = Double(r.minX); s.y = Double(r.minY)
            s.width = Double(max(1, r.width)); s.height = Double(max(1, r.height))
        }
        s.rotation = 0
        let maxR = min(abs(s.width), abs(s.height)) / 2
        s.radii = s.radii.map { min($0, maxR) }
        let r = ShapeRenderer.render(s)
        checkpoint("Forma")
        var l = Layer(name: s.kind.title, image: r.image, offset: r.origin)
        l.kind = .shape
        l.shape = s
        addLayer(l)
    }

    /// Modifica la forma attiva (colori, bordo, angoli…). Ricorda anche le scelte per le forme successive.
    func updateShape(_ body: (inout ShapeProps) -> Void) {
        guard let l = activeLayer, l.kind == .shape, var s = l.shape else {
            body(&shapeDraft)
            return
        }
        body(&s)
        guard s != l.shape else { return }
        var draft = s
        draft.rotation = 0
        shapeDraft = draft
        let r = ShapeRenderer.render(s)
        editActive("Modifica forma", coalesce: "shape") {
            $0.shape = s
            $0.image = r.image
            $0.offset = r.origin
        }
    }

    /// Come updateShape, ma senza registrare l'annullamento (per i trascinamenti: lo fa chi chiama).
    func setShape(_ id: UUID, _ s: ShapeProps) {
        let r = ShapeRenderer.render(s)
        update(id) {
            $0.shape = s
            $0.image = r.image
            $0.offset = r.origin
        }
    }

    /// Proprietà della forma ricavate dalla gabbia (rettangolo eventualmente ruotato).
    func shapeProps(_ base: ShapeProps, from q: Quad) -> ShapeProps {
        var s = base
        let w = hypot(q.br.x - q.bl.x, q.br.y - q.bl.y)
        let h = hypot(q.tl.x - q.bl.x, q.tl.y - q.bl.y)
        let c = q.center
        let a = atan2(q.br.y - q.bl.y, q.br.x - q.bl.x)
        let sw = base.width < 0 ? -1.0 : 1.0, sh = base.height < 0 ? -1.0 : 1.0
        s.width = Double(w) * sw
        s.height = Double(h) * sh
        s.x = Double(c.x) - s.width / 2
        s.y = Double(c.y) - s.height / 2
        s.rotation = Double(a)
        return s
    }

    func previewShapeTransform(_ id: UUID, quad: Quad) {
        guard let l = layers.first(where: { $0.id == id }), let base = l.shape else { return }
        let r = ShapeRenderer.render(shapeProps(base, from: quad))
        transformOverride = (id, CIImage(cgImage: r.image).transformed(by: CGAffineTransform(translationX: r.origin.x, y: r.origin.y)))
    }

    func commitShapeTransform(_ id: UUID, quad: Quad) {
        defer { transformOverride = nil; transformActive = false }
        guard let l = layers.first(where: { $0.id == id }), let base = l.shape else { return }
        let s = shapeProps(base, from: quad)
        guard s != base else { return }
        checkpoint("Trasforma forma")
        setShape(id, s)
    }

    /// Converte una forma in pixel (serve per prospettiva e distorsione).
    func rasterizeShape(_ id: UUID) {
        update(id) { $0.kind = .raster; $0.shape = nil }
    }
}
