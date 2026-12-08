import Foundation
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins

/// Secchiello, riempimenti da tastiera e pennello maschera.
extension EditorDocument {

    // MARK: Secchiello

    /// Riempie l'area di colore simile attorno al punto (come il secchiello di Photoshop).
    func bucketFill(at p: CGPoint, color: RGBAColor) {
        guard let l = activeLayer else { return }
        if l.locked { alert("Il livello «\(l.name)» è bloccato."); return }
        // Su forme e testi il secchiello cambia il loro colore.
        if l.kind == .shape { updateShape { $0.fillEnabled = true; $0.fill = color }; return }
        if l.kind == .text { updateText { $0.color = color }; return }
        guard canvasRect.contains(p) else { return }

        let source: CGImage?
        if bucketAllLayers {
            source = flattenedImage()
        } else {
            let base = Compositor.content(of: l).composited(over: CIImage(color: CIColor.clear).cropped(to: canvasRect))
            source = IU.render(base, rect: canvasRect)
        }
        guard let src = source,
              var mask = IU.floodMask(src, seed: p, tolerance: Int(bucketTolerance), contiguous: bucketContiguous) else { return }
        if let sel = selection { mask = IU.combine(sel.mask, mask, mode: .intersect) ?? mask }
        let fill = Compositor.applyMask(CIImage(color: color.ciColor).cropped(to: canvasRect), mask: mask)
        let rect = l.frame.union(canvasRect).integral
        guard let img = IU.render(fill.composited(over: Compositor.content(of: l)), rect: rect) else { return }
        checkpoint("Secchiello")
        update(l.id) { $0.image = img; $0.offset = rect.origin }
    }

    // MARK: Riempimenti da tastiera

    /// ⌥⌫ / ⌘⌫: riempie la selezione (o tutto il livello). Con `preserveTransparency` (⇧) colora solo l'oggetto.
    func fillShortcut(background: Bool, preserveTransparency: Bool) {
        let color = background ? bgColor : fgColor
        guard let l = activeLayer else { return }
        if l.locked { alert("Il livello «\(l.name)» è bloccato."); return }
        if l.kind == .shape { updateShape { $0.fillEnabled = true; $0.fill = color }; return }
        if l.kind == .text { updateText { $0.color = color }; return }
        if !preserveTransparency { fillSelection(with: color); return }

        let base = Compositor.content(of: l)
        let f = CIFilter.sourceInCompositing()
        f.inputImage = CIImage(color: color.ciColor).cropped(to: base.extent)
        f.backgroundImage = base
        guard var filled = f.outputImage else { return }
        if let sel = selection {
            let m = CIFilter.blendWithMask()
            m.inputImage = filled
            m.backgroundImage = base
            m.maskImage = IU.maskCI(sel.mask)
            filled = (m.outputImage ?? filled).cropped(to: base.extent)
        }
        guard let img = IU.render(filled, rect: l.frame) else { return }
        checkpoint("Riempi oggetto")
        update(l.id) { $0.image = img }
    }

    // MARK: Pennello maschera

    /// Maschera attuale (o tutta bianca se il livello non ne ha ancora una), senza gestione colore.
    private func baseMaskCI(_ l: Layer) -> CIImage {
        if let m = l.mask { return IU.maskCI(m) }
        return CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: canvasRect)
    }

    /// Anteprima del tratto sulla maschera: nero nasconde, bianco mostra.
    func updateMaskStroke(buffer: CIImage, reveal: Bool, opacity: Double) {
        guard let l = activeLayer else { return }
        var stroke = buffer
        if let sel = selection { stroke = Compositor.applyMask(stroke, mask: sel.mask) }
        stroke = Compositor.withOpacity(stroke, opacity)
        let v: CGFloat = reveal ? 1 : 0
        let f = CIFilter.blendWithAlphaMask()
        f.inputImage = CIImage(color: CIColor(red: v, green: v, blue: v)).cropped(to: canvasRect)
        f.backgroundImage = baseMaskCI(l)
        f.maskImage = stroke
        maskOverride = (l.id, (f.outputImage ?? baseMaskCI(l)).cropped(to: canvasRect))
    }

    func commitMaskStroke() {
        guard let o = maskOverride else { return }
        maskOverride = nil
        guard let m = IU.renderMask(o.image, rect: canvasRect) else { return }
        checkpoint("Pennello maschera")
        update(o.id) { $0.mask = m; $0.maskEnabled = true }
    }
}
