import Foundation
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Combina i livelli (regolazioni, effetti, maschere, opacità, fusione) con Core Image.
/// Copie ridotte (1/2, 1/4, …) delle immagini, per disegnare velocemente quando lo zoom è basso.
enum ProxyCache {
    private struct Key: Hashable { let id: ObjectIdentifier; let level: Int }
    private static let lock = NSLock()
    private static var store: [Key: (src: CGImage, img: CGImage)] = [:]

    static func image(_ img: CGImage, level: Int, gray: Bool = false) -> CGImage {
        guard level > 0 else { return img }
        let key = Key(id: ObjectIdentifier(img), level: level)
        lock.lock()
        if let hit = store[key], hit.src === img { lock.unlock(); return hit.img }
        lock.unlock()
        let d = 1 << level
        let w = max(1, (img.width + d - 1) / d), h = max(1, (img.height + d - 1) / d)
        let p = (gray ? IU.resampleMask(img, width: w, height: h) : IU.resampleCG(img, width: w, height: h)) ?? img
        lock.lock()
        if store.count > 120 { store.removeAll() }
        store[key] = (img, p)
        lock.unlock()
        return p
    }

    /// CIImage della copia ridotta, già scalata alle dimensioni esatte (originale × scala).
    static func ciImage(_ img: CGImage, level: Int, gray: Bool = false) -> CIImage {
        let p = image(img, level: level, gray: gray)
        let ci = gray ? IU.maskCI(p) : CIImage(cgImage: p)
        guard level > 0 else { return ci }
        let s = 1 / CGFloat(1 << level)
        return ci.transformed(by: CGAffineTransform(scaleX: CGFloat(img.width) * s / CGFloat(p.width),
                                                    y: CGFloat(img.height) * s / CGFloat(p.height)))
    }
}

enum Compositor {

    static func scale(_ level: Int) -> CGFloat { 1 / CGFloat(1 << level) }

    static func content(of layer: Layer, level: Int = 0) -> CIImage {
        let s = scale(level)
        return ProxyCache.ciImage(layer.image, level: level)
            .transformed(by: CGAffineTransform(translationX: layer.offset.x * s, y: layer.offset.y * s))
    }

    /// Livello pronto per la fusione: contenuto + regolazioni + effetti + maschera + opacità.
    /// `level` > 0 lavora su una copia ridotta (1/2^level) per l'anteprima a schermo.
    static func renderedParts(_ layer: Layer, contentOverride: CIImage? = nil, maskOverride: CIImage? = nil,
                              includeOpacity: Bool = true, level: Int = 0) -> LayerParts {
        let s = scale(level)
        var img = contentOverride ?? content(of: layer, level: level)
        img = adjusted(img, layer.adjust, scale: s)
        var parts = layer.effects.any ? EffectsRenderer.parts(img, layer.effects, scale: s) : LayerParts(below: [], body: img)
        func finish(_ i: CIImage) -> CIImage {
            var r = i
            if let mo = maskOverride {
                let f = CIFilter.blendWithMask()
                f.inputImage = r; f.backgroundImage = CIImage.empty(); f.maskImage = mo
                r = (f.outputImage ?? r).cropped(to: r.extent)
            } else if let m = layer.mask, layer.maskEnabled {
                r = applyMask(r, mask: m, level: level)
            }
            if includeOpacity { r = withOpacity(r, layer.opacity) }
            return r
        }
        parts.body = finish(parts.body)
        parts.below = parts.below.map { (finish($0.image), $0.blend) }
        return parts
    }

    /// Livello con tutti gli effetti in un'unica immagine (per unire, applicare, copiare).
    static func rendered(_ layer: Layer, contentOverride: CIImage? = nil, includeOpacity: Bool = true, level: Int = 0) -> CIImage {
        renderedParts(layer, contentOverride: contentOverride, includeOpacity: includeOpacity, level: level).flattened()
    }

    static func composite(_ layers: [Layer], canvas: CGSize, overrides: [UUID: CIImage] = [:],
                          maskOverrides: [UUID: CIImage] = [:], level: Int = 0) -> CIImage {
        let s = scale(level)
        let rect = CGRect(x: 0, y: 0, width: canvas.width * s, height: canvas.height * s)
        var acc = CIImage(color: CIColor.clear).cropped(to: rect)
        for layer in layers where layer.visible {
            let parts = renderedParts(layer, contentOverride: overrides[layer.id], maskOverride: maskOverrides[layer.id], level: level)
            for b in parts.below { acc = blend(b.image, over: acc, mode: b.blend) }
            acc = blend(parts.body, over: acc, mode: layer.blendMode)
        }
        return acc.cropped(to: rect)
    }

    static func blend(_ top: CIImage, over bottom: CIImage, mode: LayerBlendMode) -> CIImage {
        if mode == .normal { return top.composited(over: bottom) }
        guard let f = CIFilter(name: mode.ciFilterName) else { return top.composited(over: bottom) }
        f.setValue(top, forKey: kCIInputImageKey)
        f.setValue(bottom, forKey: kCIInputBackgroundImageKey)
        return f.outputImage ?? top.composited(over: bottom)
    }

    static func withOpacity(_ img: CIImage, _ o: Double) -> CIImage {
        if o >= 0.999 { return img }
        let f = CIFilter.colorMatrix()
        f.inputImage = img
        f.aVector = CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, o)))
        return f.outputImage ?? img
    }

    static func applyMask(_ img: CIImage, mask: CGImage, level: Int = 0) -> CIImage {
        let f = CIFilter.blendWithMask()
        f.inputImage = img
        f.backgroundImage = CIImage.empty()
        f.maskImage = ProxyCache.ciImage(mask, level: level, gray: true)
        return (f.outputImage ?? img).cropped(to: img.extent)
    }

    // MARK: Regolazioni

    static func adjusted(_ input: CIImage, _ s: AdjustmentSettings, scale k: CGFloat = 1) -> CIImage {
        if s.isIdentity { return input }
        let extent = input.extent
        var img = input

        if s.exposure != 0 {
            let f = CIFilter.exposureAdjust(); f.inputImage = img; f.ev = Float(s.exposure)
            img = f.outputImage ?? img
        }
        if s.brightness != 0 || s.contrast != 1 || s.saturation != 1 {
            let f = CIFilter.colorControls(); f.inputImage = img
            f.brightness = Float(s.brightness); f.contrast = Float(s.contrast); f.saturation = Float(s.saturation)
            img = f.outputImage ?? img
        }
        if s.highlights != 0 || s.shadows != 0 {
            let f = CIFilter.highlightShadowAdjust(); f.inputImage = img
            f.highlightAmount = Float(1 + s.highlights); f.shadowAmount = Float(s.shadows)
            img = f.outputImage ?? img
        }
        if s.gamma != 1 {
            let f = CIFilter.gammaAdjust(); f.inputImage = img; f.power = Float(s.gamma)
            img = f.outputImage ?? img
        }
        if s.vibrance != 0 {
            let f = CIFilter.vibrance(); f.inputImage = img; f.amount = Float(s.vibrance)
            img = f.outputImage ?? img
        }
        if s.temperature != 0 || s.tint != 0 {
            let f = CIFilter.temperatureAndTint(); f.inputImage = img
            f.neutral = CIVector(x: 6500 + CGFloat(s.temperature) * 40, y: CGFloat(s.tint))
            f.targetNeutral = CIVector(x: 6500, y: 0)
            img = f.outputImage ?? img
        }
        if s.hue != 0 {
            let f = CIFilter.hueAdjust(); f.inputImage = img; f.angle = Float(s.hue * .pi / 180)
            img = f.outputImage ?? img
        }
        if s.noiseReduction > 0 {
            let f = CIFilter.noiseReduction(); f.inputImage = img
            f.noiseLevel = Float(s.noiseReduction * 0.08); f.sharpness = 0.4
            img = f.outputImage ?? img
        }
        if s.sharpen > 0 {
            let f = CIFilter.sharpenLuminance(); f.inputImage = img; f.sharpness = Float(s.sharpen)
            img = f.outputImage ?? img
        }
        if s.blur > 0 {
            img = img.clampedToExtent().applyingGaussianBlur(sigma: s.blur * Double(k)).cropped(to: extent)
        }
        if s.grayscale {
            let f = CIFilter.photoEffectMono(); f.inputImage = img
            img = f.outputImage ?? img
        }
        if s.sepia > 0 {
            let f = CIFilter.sepiaTone(); f.inputImage = img; f.intensity = Float(s.sepia)
            img = f.outputImage ?? img
        }
        if s.invert {
            let f = CIFilter.colorInvert(); f.inputImage = img
            img = f.outputImage ?? img
        }
        if s.vignette > 0 {
            let f = CIFilter.vignetteEffect(); f.inputImage = img
            f.center = CGPoint(x: extent.midX, y: extent.midY)
            f.radius = Float(min(extent.width, extent.height) * 0.55)
            f.intensity = Float(s.vignette)
            f.falloff = 0.6
            img = f.outputImage ?? img
        }
        return img.cropped(to: extent)
    }

}

/// Trasforma le proprietà di testo in immagine.
enum TextRenderer {
    static func font(_ t: TextProps, scale: CGFloat = 1) -> NSFont {
        var traits: NSFontTraitMask = []
        if t.bold { traits.insert(.boldFontMask) }
        if t.italic { traits.insert(.italicFontMask) }
        let size = max(1, CGFloat(t.fontSize) * scale)
        return NSFontManager.shared.font(withFamily: t.fontFamily, traits: traits, weight: t.bold ? 9 : 5, size: size)
            ?? NSFont.systemFont(ofSize: size, weight: t.bold ? .bold : .regular)
    }

    /// Attributi del testo (usati sia per disegnare il livello sia per il campo di modifica sulla tela).
    static func attributes(_ t: TextProps, scale: CGFloat = 1) -> [NSAttributedString.Key: Any] {
        let para = NSMutableParagraphStyle()
        para.alignment = t.align.ns
        para.lineHeightMultiple = CGFloat(max(0.5, t.lineSpacing))
        para.lineBreakMode = .byWordWrapping
        // Sillabazione: il testo giustificato resta uniforme senza allargare troppo le lettere.
        para.usesDefaultHyphenation = t.align == .justify
        var attrs: [NSAttributedString.Key: Any] = [.font: font(t, scale: scale),
                                                     .foregroundColor: t.color.nsColor,
                                                     .paragraphStyle: para]
        // La spaziatura va aggiunta solo se diversa da zero: altrimenti il giustificato allarga le lettere.
        if t.tracking != 0 { attrs[.kern] = CGFloat(t.tracking / 1000 * t.fontSize) * scale }
        return attrs
    }

    /// Margine attorno al testo "punto".
    static func pad(_ t: TextProps) -> CGFloat { ceil(CGFloat(t.fontSize) * 0.2) }

    static func render(_ t: TextProps) -> CGImage {
        let str = NSAttributedString(string: t.text.isEmpty ? " " : t.text, attributes: attributes(t))
        let w: Int, h: Int
        let drawRect: CGRect
        if t.isBox, let bw = t.boxWidth, let bh = t.boxHeight {
            w = max(1, Int(bw.rounded())); h = max(1, Int(bh.rounded()))
            drawRect = CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h))
        } else {
            let bounds = str.boundingRect(with: CGSize(width: 100_000, height: 100_000),
                                          options: [.usesLineFragmentOrigin, .usesFontLeading])
            let p = pad(t)
            w = Int(ceil(bounds.width + p * 2)); h = Int(ceil(bounds.height + p * 2))
            drawRect = CGRect(x: p, y: p, width: ceil(bounds.width) + 1, height: ceil(bounds.height) + 1)
        }
        guard let ctx = IU.rgbaContext(width: w, height: h) else { return IU.solidImage(size: CGSize(width: 1, height: 1), color: nil) }
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        str.draw(in: drawRect)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage() ?? IU.solidImage(size: CGSize(width: 1, height: 1), color: nil)
    }
}
