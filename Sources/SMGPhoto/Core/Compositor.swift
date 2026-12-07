import Foundation
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Combina i livelli (regolazioni, effetti, maschere, opacità, fusione) con Core Image.
enum Compositor {

    static func content(of layer: Layer) -> CIImage {
        CIImage(cgImage: layer.image)
            .transformed(by: CGAffineTransform(translationX: layer.offset.x, y: layer.offset.y))
    }

    /// Livello pronto per la fusione: contenuto + regolazioni + effetti + maschera + opacità.
    static func rendered(_ layer: Layer, contentOverride: CIImage? = nil, includeOpacity: Bool = true) -> CIImage {
        var img = contentOverride ?? content(of: layer)
        img = adjusted(img, layer.adjust)
        if layer.effects.any { img = applyEffects(img, layer.effects) }
        if let m = layer.mask, layer.maskEnabled { img = applyMask(img, mask: m) }
        if includeOpacity { img = withOpacity(img, layer.opacity) }
        return img
    }

    static func composite(_ layers: [Layer], canvas: CGSize, overrides: [UUID: CIImage] = [:]) -> CIImage {
        let rect = CGRect(origin: .zero, size: canvas)
        var acc = CIImage(color: CIColor.clear).cropped(to: rect)
        for layer in layers where layer.visible {
            let img = rendered(layer, contentOverride: overrides[layer.id])
            acc = blend(img, over: acc, mode: layer.blendMode)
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

    static func applyMask(_ img: CIImage, mask: CGImage) -> CIImage {
        let f = CIFilter.blendWithMask()
        f.inputImage = img
        f.backgroundImage = CIImage.empty()
        f.maskImage = IU.maskCI(mask)
        return (f.outputImage ?? img).cropped(to: img.extent)
    }

    // MARK: Regolazioni

    static func adjusted(_ input: CIImage, _ s: AdjustmentSettings) -> CIImage {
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
            img = img.clampedToExtent().applyingGaussianBlur(sigma: s.blur).cropped(to: extent)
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

    // MARK: Effetti

    /// Sagoma del livello riempita con un colore (usata per ombra, traccia, bagliore).
    static func silhouette(_ img: CIImage, color: RGBAColor, opacity: Double) -> CIImage {
        let solid = CIImage(color: CIColor(red: CGFloat(color.r), green: CGFloat(color.g),
                                           blue: CGFloat(color.b), alpha: CGFloat(opacity)))
        let f = CIFilter.blendWithAlphaMask()
        f.inputImage = solid
        f.backgroundImage = CIImage.empty()
        f.maskImage = img
        return (f.outputImage ?? img).cropped(to: img.extent)
    }

    static func padded(_ img: CIImage, by r: CGFloat) -> CIImage {
        img.composited(over: CIImage(color: CIColor.clear).cropped(to: img.extent.insetBy(dx: -r, dy: -r)))
    }

    static func applyEffects(_ img: CIImage, _ fx: LayerEffects) -> CIImage {
        var below: [CIImage] = []

        if fx.shadow.enabled {
            let s = fx.shadow
            let a = s.angle * .pi / 180
            let sil = silhouette(img, color: s.color, opacity: s.opacity)
            let blurred = s.blur > 0 ? sil.applyingGaussianBlur(sigma: s.blur / 2) : sil
            below.append(blurred.transformed(by: CGAffineTransform(translationX: CGFloat(-cos(a) * s.distance),
                                                                     y: CGFloat(-sin(a) * s.distance))))
        }
        if fx.glow.enabled {
            let g = fx.glow
            let base = padded(img, by: CGFloat(g.size) * 2)
            let sil = silhouette(base, color: g.color, opacity: g.opacity)
            let f = CIFilter.morphologyMaximum(); f.inputImage = sil; f.radius = Float(g.size * 0.3)
            let grown = f.outputImage ?? sil
            below.append(grown.applyingGaussianBlur(sigma: g.size / 2))
        }
        if fx.stroke.enabled {
            let s = fx.stroke
            let base = padded(img, by: CGFloat(s.size) + 2)
            let sil = silhouette(base, color: s.color, opacity: s.opacity)
            let f = CIFilter.morphologyMaximum(); f.inputImage = sil; f.radius = Float(s.size)
            below.append(f.outputImage ?? sil)
        }

        var result = img
        for b in below.reversed() { result = result.composited(over: b) }
        return result
    }
}

/// Trasforma le proprietà di testo in immagine.
enum TextRenderer {
    static func font(_ t: TextProps) -> NSFont {
        var traits: NSFontTraitMask = []
        if t.bold { traits.insert(.boldFontMask) }
        if t.italic { traits.insert(.italicFontMask) }
        let size = CGFloat(max(1, t.fontSize))
        return NSFontManager.shared.font(withFamily: t.fontFamily, traits: traits, weight: t.bold ? 9 : 5, size: size)
            ?? NSFont.systemFont(ofSize: size, weight: t.bold ? .bold : .regular)
    }

    static func render(_ t: TextProps) -> CGImage {
        let attrs: [NSAttributedString.Key: Any] = [.font: font(t), .foregroundColor: t.color.nsColor]
        let str = NSAttributedString(string: t.text.isEmpty ? " " : t.text, attributes: attrs)
        let bounds = str.boundingRect(with: CGSize(width: 100_000, height: 100_000),
                                      options: [.usesLineFragmentOrigin, .usesFontLeading])
        let pad = ceil(CGFloat(t.fontSize) * 0.2)
        let w = Int(ceil(bounds.width + pad * 2)), h = Int(ceil(bounds.height + pad * 2))
        guard let ctx = IU.rgbaContext(width: w, height: h) else { return IU.solidImage(size: CGSize(width: 1, height: 1), color: nil) }
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        str.draw(in: CGRect(x: pad, y: pad, width: ceil(bounds.width) + 1, height: ceil(bounds.height) + 1))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage() ?? IU.solidImage(size: CGSize(width: 1, height: 1), color: nil)
    }
}
