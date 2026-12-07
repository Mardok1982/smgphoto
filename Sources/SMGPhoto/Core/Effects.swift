import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - Modello degli effetti di livello (come gli "Stili livello" di Photoshop)

enum StrokePosition: String, Codable, CaseIterable, Identifiable {
    case outside, inside, center
    var id: String { rawValue }
    var title: String {
        switch self {
        case .outside: "Esterna"
        case .inside: "Interna"
        case .center: "Al centro"
        }
    }
}

struct ShadowEffect: Codable, Equatable {
    var enabled = false
    var color = RGBAColor.black
    var opacity = 0.6
    var blend: LayerBlendMode = .multiply
    var angle = 120.0
    var distance = 12.0
    var spread = 0.0        // 0…1 (ombra interna: "contrazione")
    var size = 14.0
}

struct GlowEffect: Codable, Equatable {
    var enabled = false
    var color = RGBAColor(r: 1, g: 0.92, b: 0.6)
    var opacity = 0.75
    var blend: LayerBlendMode = .screen
    var spread = 0.0
    var size = 20.0
}

struct StrokeEffect: Codable, Equatable {
    var enabled = false
    var color = RGBAColor.white
    var opacity = 1.0
    var blend: LayerBlendMode = .normal
    var size = 4.0
    var position: StrokePosition = .outside
}

struct BevelEffect: Codable, Equatable {
    var enabled = false
    var depth = 1.0         // 0.1…5
    var size = 10.0
    var soften = 0.0
    var angle = 120.0
    var up = true
    var highlightColor = RGBAColor.white
    var highlightOpacity = 0.75
    var shadowColor = RGBAColor.black
    var shadowOpacity = 0.6
}

struct ColorOverlayEffect: Codable, Equatable {
    var enabled = false
    var color = RGBAColor(r: 0.9, g: 0.2, b: 0.2)
    var opacity = 1.0
    var blend: LayerBlendMode = .normal
}

struct GradientOverlayEffect: Codable, Equatable {
    var enabled = false
    var color1 = RGBAColor.black
    var color2 = RGBAColor.white
    var opacity = 1.0
    var blend: LayerBlendMode = .normal
    var angle = 90.0
    var reverse = false
}

struct LayerEffects: Codable, Equatable {
    var dropShadow = ShadowEffect()
    var innerShadow = ShadowEffect(opacity: 0.5, distance: 6, size: 10)
    var outerGlow = GlowEffect()
    var innerGlow = GlowEffect(size: 12)
    var bevel = BevelEffect()
    var colorOverlay = ColorOverlayEffect()
    var gradientOverlay = GradientOverlayEffect()
    var stroke = StrokeEffect()

    var any: Bool {
        dropShadow.enabled || innerShadow.enabled || outerGlow.enabled || innerGlow.enabled ||
        bevel.enabled || colorOverlay.enabled || gradientOverlay.enabled || stroke.enabled
    }
}

// Lettura tollerante: i documenti salvati con versioni precedenti si aprono comunque.
extension KeyedDecodingContainer {
    func v<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }
}

extension ShadowEffect {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self); let d = ShadowEffect()
        self.init(enabled: c.v(.enabled, d.enabled), color: c.v(.color, d.color), opacity: c.v(.opacity, d.opacity),
                  blend: c.v(.blend, d.blend), angle: c.v(.angle, d.angle), distance: c.v(.distance, d.distance),
                  spread: c.v(.spread, d.spread), size: c.v(.size, d.size))
    }
}

extension GlowEffect {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self); let d = GlowEffect()
        self.init(enabled: c.v(.enabled, d.enabled), color: c.v(.color, d.color), opacity: c.v(.opacity, d.opacity),
                  blend: c.v(.blend, d.blend), spread: c.v(.spread, d.spread), size: c.v(.size, d.size))
    }
}

extension StrokeEffect {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self); let d = StrokeEffect()
        self.init(enabled: c.v(.enabled, d.enabled), color: c.v(.color, d.color), opacity: c.v(.opacity, d.opacity),
                  blend: c.v(.blend, d.blend), size: c.v(.size, d.size), position: c.v(.position, d.position))
    }
}

extension BevelEffect {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self); let d = BevelEffect()
        self.init(enabled: c.v(.enabled, d.enabled), depth: c.v(.depth, d.depth), size: c.v(.size, d.size),
                  soften: c.v(.soften, d.soften), angle: c.v(.angle, d.angle), up: c.v(.up, d.up),
                  highlightColor: c.v(.highlightColor, d.highlightColor), highlightOpacity: c.v(.highlightOpacity, d.highlightOpacity),
                  shadowColor: c.v(.shadowColor, d.shadowColor), shadowOpacity: c.v(.shadowOpacity, d.shadowOpacity))
    }
}

extension ColorOverlayEffect {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self); let d = ColorOverlayEffect()
        self.init(enabled: c.v(.enabled, d.enabled), color: c.v(.color, d.color), opacity: c.v(.opacity, d.opacity),
                  blend: c.v(.blend, d.blend))
    }
}

extension GradientOverlayEffect {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self); let d = GradientOverlayEffect()
        self.init(enabled: c.v(.enabled, d.enabled), color1: c.v(.color1, d.color1), color2: c.v(.color2, d.color2),
                  opacity: c.v(.opacity, d.opacity), blend: c.v(.blend, d.blend), angle: c.v(.angle, d.angle),
                  reverse: c.v(.reverse, d.reverse))
    }
}

extension LayerEffects {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self); let d = LayerEffects()
        self.init(dropShadow: c.v(.dropShadow, d.dropShadow), innerShadow: c.v(.innerShadow, d.innerShadow),
                  outerGlow: c.v(.outerGlow, d.outerGlow), innerGlow: c.v(.innerGlow, d.innerGlow),
                  bevel: c.v(.bevel, d.bevel), colorOverlay: c.v(.colorOverlay, d.colorOverlay),
                  gradientOverlay: c.v(.gradientOverlay, d.gradientOverlay), stroke: c.v(.stroke, d.stroke))
    }
}

// MARK: - Disegno degli effetti con Core Image

/// Parti di un livello con effetti: quelle sotto (ombra, bagliore, traccia esterna) hanno un proprio
/// metodo di fusione con ciò che sta sotto il livello; il "corpo" ha già sopra gli effetti interni.
struct LayerParts {
    var below: [(image: CIImage, blend: LayerBlendMode)]
    var body: CIImage

    func flattened() -> CIImage {
        var acc = CIImage.empty()
        for b in below { acc = b.image.composited(over: acc) }
        return body.composited(over: acc)
    }
}

enum EffectsRenderer {

    static func solid(_ c: RGBAColor, opacity: Double) -> CIImage {
        CIImage(color: CIColor(red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(opacity)))
    }

    /// Sagoma del livello riempita con un colore.
    static func silhouette(_ img: CIImage, color: RGBAColor, opacity: Double) -> CIImage {
        let f = CIFilter.blendWithAlphaMask()
        f.inputImage = solid(color, opacity: opacity)
        f.backgroundImage = CIImage.empty()
        f.maskImage = img
        return (f.outputImage ?? img).cropped(to: img.extent)
    }

    /// Colore ovunque TRANNE dove c'è il livello (per ombra e bagliore interni).
    static func inverseSilhouette(_ img: CIImage, color: RGBAColor, opacity: Double, rect: CGRect) -> CIImage {
        let f = CIFilter.sourceOutCompositing()
        f.inputImage = solid(color, opacity: opacity).cropped(to: rect)
        f.backgroundImage = img
        return f.outputImage ?? CIImage.empty()
    }

    static func padded(_ img: CIImage, by r: CGFloat) -> CIImage {
        img.composited(over: CIImage(color: CIColor.clear).cropped(to: img.extent.insetBy(dx: -r, dy: -r)))
    }

    static func dilate(_ img: CIImage, _ r: CGFloat) -> CIImage {
        guard r >= 0.5 else { return img }
        let f = CIFilter.morphologyMaximum(); f.inputImage = padded(img, by: r + 1); f.radius = Float(r)
        return f.outputImage ?? img
    }

    static func erode(_ img: CIImage, _ r: CGFloat) -> CIImage {
        guard r >= 0.5 else { return img }
        let f = CIFilter.morphologyMinimum(); f.inputImage = padded(img, by: 1); f.radius = Float(r)
        return f.outputImage ?? img
    }

    static func blur(_ img: CIImage, _ sigma: CGFloat) -> CIImage {
        sigma >= 0.3 ? img.applyingGaussianBlur(sigma: Double(sigma)) : img
    }

    /// Tiene l'effetto solo dentro la forma del livello.
    static func clipped(_ effect: CIImage, to img: CIImage) -> CIImage {
        let f = CIFilter.sourceInCompositing(); f.inputImage = effect; f.backgroundImage = img
        return f.outputImage ?? effect
    }

    static func offset(_ img: CIImage, angle: Double, distance: CGFloat) -> CIImage {
        let a = angle * .pi / 180
        return img.transformed(by: CGAffineTransform(translationX: -CGFloat(cos(a)) * distance,
                                                     y: -CGFloat(sin(a)) * distance))
    }

    static func withOpacity(_ img: CIImage, _ o: Double) -> CIImage { Compositor.withOpacity(img, o) }

    static func parts(_ img: CIImage, _ fx: LayerEffects, scale k: CGFloat) -> LayerParts {
        var below: [(image: CIImage, blend: LayerBlendMode)] = []
        var body = img
        let ext = img.extent

        // Ombra esterna
        if fx.dropShadow.enabled {
            let s = fx.dropShadow
            let size = CGFloat(s.size) * k
            var sh = silhouette(img, color: s.color, opacity: s.opacity)
            sh = dilate(sh, size * CGFloat(s.spread))
            sh = blur(sh, size * CGFloat(1 - s.spread) / 2)
            below.append((offset(sh, angle: s.angle, distance: CGFloat(s.distance) * k), s.blend))
        }
        // Bagliore esterno
        if fx.outerGlow.enabled {
            let g = fx.outerGlow
            let size = CGFloat(g.size) * k
            var gl = silhouette(padded(img, by: size * 2), color: g.color, opacity: g.opacity)
            gl = dilate(gl, max(size * CGFloat(g.spread), size * 0.15))
            gl = blur(gl, size * CGFloat(1 - g.spread) / 2)
            below.append((gl, g.blend))
        }
        // Traccia esterna (sotto il livello)
        if fx.stroke.enabled && fx.stroke.position == .outside {
            let s = fx.stroke
            let st = dilate(silhouette(img, color: s.color, opacity: s.opacity), CGFloat(s.size) * k)
            below.append((st, s.blend))
        }

        // Sovrapposizione sfumatura
        if fx.gradientOverlay.enabled {
            let g = fx.gradientOverlay
            let a = g.angle * .pi / 180
            let dir = CGPoint(x: cos(a), y: sin(a))
            let half = (abs(ext.width * dir.x) + abs(ext.height * dir.y)) / 2
            let c = CGPoint(x: ext.midX, y: ext.midY)
            let f = CIFilter.linearGradient()
            f.point0 = CGPoint(x: c.x - dir.x * half, y: c.y - dir.y * half)
            f.point1 = CGPoint(x: c.x + dir.x * half, y: c.y + dir.y * half)
            f.color0 = (g.reverse ? g.color2 : g.color1).ciColor
            f.color1 = (g.reverse ? g.color1 : g.color2).ciColor
            if let grad = f.outputImage {
                let ov = withOpacity(clipped(grad.cropped(to: ext), to: img), g.opacity)
                body = clipped(Compositor.blend(ov, over: body, mode: g.blend), to: img)
            }
        }
        // Sovrapposizione colore
        if fx.colorOverlay.enabled {
            let o = fx.colorOverlay
            let ov = clipped(solid(o.color, opacity: o.opacity).cropped(to: ext), to: img)
            body = clipped(Compositor.blend(ov, over: body, mode: o.blend), to: img)
        }
        // Bagliore interno
        if fx.innerGlow.enabled {
            let g = fx.innerGlow
            let size = CGFloat(g.size) * k
            var gl = inverseSilhouette(img, color: g.color, opacity: g.opacity, rect: ext.insetBy(dx: -size * 2, dy: -size * 2))
            gl = dilate(gl, size * CGFloat(g.spread))
            gl = blur(gl, size * CGFloat(1 - g.spread) / 2)
            body = Compositor.blend(clipped(gl, to: img), over: body, mode: g.blend)
        }
        // Ombra interna
        if fx.innerShadow.enabled {
            let s = fx.innerShadow
            let size = CGFloat(s.size) * k
            let dist = CGFloat(s.distance) * k
            var sh = inverseSilhouette(img, color: s.color, opacity: s.opacity,
                                       rect: ext.insetBy(dx: -(size * 2 + dist), dy: -(size * 2 + dist)))
            sh = dilate(sh, size * CGFloat(s.spread))
            sh = blur(sh, size * CGFloat(1 - s.spread) / 2)
            sh = offset(sh, angle: s.angle, distance: dist)
            body = Compositor.blend(clipped(sh, to: img), over: body, mode: s.blend)
        }
        // Smusso ed effetto rilievo
        if fx.bevel.enabled {
            body = bevel(body, shape: img, fx.bevel, scale: k)
        }
        // Traccia interna / al centro (sopra il livello)
        if fx.stroke.enabled && fx.stroke.position != .outside {
            let s = fx.stroke
            let w = CGFloat(s.size) * k
            let sil = silhouette(img, color: s.color, opacity: s.opacity)
            let outer = s.position == .center ? dilate(sil, w / 2) : sil
            let inner = erode(sil, s.position == .center ? w / 2 : w)
            let f = CIFilter.sourceOutCompositing(); f.inputImage = outer; f.backgroundImage = inner
            if let ring = f.outputImage {
                if s.position == .center {
                    body = Compositor.blend(ring, over: body, mode: s.blend)
                } else {
                    body = clipped(Compositor.blend(ring, over: body, mode: s.blend), to: img)
                }
            }
        }
        return LayerParts(below: below, body: body)
    }

    /// Luce e ombra calcolate da una "mappa di altezza" ricavata dalla forma del livello.
    static func bevel(_ body: CIImage, shape img: CIImage, _ b: BevelEffect, scale k: CGFloat) -> CIImage {
        let ext = img.extent
        let size = max(1, CGFloat(b.size) * k)
        let rect = ext.insetBy(dx: -size * 2, dy: -size * 2)
        // Altezza = alfa sfocato, in scala di grigi opaca.
        let gray = silhouette(img, color: .white, opacity: 1)
            .composited(over: CIImage(color: CIColor.black).cropped(to: rect))
        let h = blur(gray.clampedToExtent(), size / 2 + CGFloat(b.soften) * k).cropped(to: rect)
        let a = b.angle * .pi / 180
        let d = max(1, size * 0.25)
        let dx = CGFloat(cos(a)) * d, dy = CGFloat(sin(a)) * d
        // hTowardLight(x) = h(x + d·L), hAway(x) = h(x − d·L)
        let toward = h.transformed(by: CGAffineTransform(translationX: -dx, y: -dy))
        let away = h.transformed(by: CGAffineTransform(translationX: dx, y: dy))

        // Metto "verso la luce" nel canale rosso e "lontano" nel verde, poi li combino in un'unica immagine opaca.
        func channel(_ i: CIImage, red: Bool) -> CIImage {
            let f = CIFilter.colorMatrix(); f.inputImage = i
            f.rVector = red ? CIVector(x: 1, y: 0, z: 0, w: 0) : CIVector(x: 0, y: 0, z: 0, w: 0)
            f.gVector = red ? CIVector(x: 0, y: 0, z: 0, w: 0) : CIVector(x: 1, y: 0, z: 0, w: 0)
            f.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            return f.outputImage ?? i
        }
        let mx = CIFilter.maximumCompositing()
        mx.inputImage = channel(toward, red: true)
        mx.backgroundImage = channel(away, red: false)
        guard let both = mx.outputImage?.cropped(to: rect) else { return body }
        // luce = k·(lontano − verso), ombra = k·(verso − lontano)
        let kk = CGFloat(max(0.1, b.depth)) * 3 * (b.up ? 1 : -1)
        func mask(_ sign: CGFloat) -> CIImage {
            let f = CIFilter.colorMatrix(); f.inputImage = both
            let v = CIVector(x: -kk * sign, y: kk * sign, z: 0, w: 0)
            f.rVector = v; f.gVector = v; f.bVector = v
            let cl = CIFilter.colorClamp(); cl.inputImage = f.outputImage
            return cl.outputImage ?? both
        }
        let lightMask = mask(1)
        let darkMask = mask(-1)

        func toned(_ mask: CIImage, _ c: RGBAColor, _ o: Double) -> CIImage {
            let m = CIFilter.maskToAlpha(); m.inputImage = mask
            let f = CIFilter.blendWithAlphaMask()
            f.inputImage = solid(c, opacity: o).cropped(to: rect)
            f.backgroundImage = CIImage.empty()
            f.maskImage = m.outputImage
            return clipped(f.outputImage ?? CIImage.empty(), to: img)
        }
        var out = Compositor.blend(toned(lightMask, b.highlightColor, b.highlightOpacity), over: body, mode: .screen)
        out = Compositor.blend(toned(darkMask, b.shadowColor, b.shadowOpacity), over: out, mode: .multiply)
        return clipped(out, to: img)
    }
}
