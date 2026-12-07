import Foundation
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// Formati dei social (dimensioni consigliate in pixel).
struct SocialFormat: Identifiable, Hashable {
    let id: String
    let platform: String
    let name: String
    let width: Int
    let height: Int

    var title: String { "\(platform) · \(name)" }
    var ratioLabel: String {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let g = gcd(width, height)
        let rw = width / g, rh = height / g
        return rw > 30 ? String(format: "%.2f:1", Double(width) / Double(height)) : "\(rw):\(rh)"
    }

    static let all: [SocialFormat] = [
        SocialFormat(id: "ig-square", platform: "Instagram", name: "Post quadrato", width: 1080, height: 1080),
        SocialFormat(id: "ig-portrait", platform: "Instagram", name: "Post verticale", width: 1080, height: 1350),
        SocialFormat(id: "ig-landscape", platform: "Instagram", name: "Post orizzontale", width: 1080, height: 566),
        SocialFormat(id: "ig-story", platform: "Instagram", name: "Storia / Reel", width: 1080, height: 1920),
        SocialFormat(id: "fb-post", platform: "Facebook", name: "Post / link", width: 1200, height: 630),
        SocialFormat(id: "fb-cover", platform: "Facebook", name: "Copertina pagina", width: 1640, height: 624),
        SocialFormat(id: "fb-event", platform: "Facebook", name: "Copertina evento", width: 1920, height: 1005),
        SocialFormat(id: "x-post", platform: "X", name: "Post", width: 1600, height: 900),
        SocialFormat(id: "x-header", platform: "X", name: "Intestazione profilo", width: 1500, height: 500),
        SocialFormat(id: "li-post", platform: "LinkedIn", name: "Post", width: 1200, height: 627),
        SocialFormat(id: "li-cover", platform: "LinkedIn", name: "Copertina profilo", width: 1584, height: 396),
        SocialFormat(id: "yt-thumb", platform: "YouTube", name: "Miniatura video", width: 1280, height: 720),
        SocialFormat(id: "yt-banner", platform: "YouTube", name: "Banner canale", width: 2560, height: 1440),
        SocialFormat(id: "tiktok", platform: "TikTok", name: "Video / foto", width: 1080, height: 1920),
        SocialFormat(id: "pin", platform: "Pinterest", name: "Pin", width: 1000, height: 1500),
        SocialFormat(id: "wa-status", platform: "WhatsApp", name: "Stato", width: 1080, height: 1920),
        SocialFormat(id: "threads", platform: "Threads", name: "Post", width: 1080, height: 1350)
    ]

    static let defaultSelection: Set<String> = ["ig-square", "ig-portrait", "ig-story", "fb-post", "x-post", "li-post", "yt-thumb"]
}

enum SocialFitMode: String, CaseIterable, Identifiable {
    case smartCrop, blurBackground, colorBackground
    var id: String { rawValue }
    var title: String {
        switch self {
        case .smartCrop: "Ritaglio intelligente"
        case .blurBackground: "Intera, sfondo sfocato"
        case .colorBackground: "Intera, sfondo a colore"
        }
    }
    var help: String {
        switch self {
        case .smartCrop: "Riempie tutto il formato e taglia tenendo al centro il soggetto (riconosciuto dall'AI del Mac)."
        case .blurBackground: "Mostra l'immagine intera e riempie lo spazio vuoto con una versione sfocata della stessa immagine."
        case .colorBackground: "Mostra l'immagine intera su uno sfondo a tinta unita (colore di sfondo)."
        }
    }
}

/// Crea le versioni dell'immagine per i vari formati social.
enum SocialResizer {

    /// Area d'interesse: unione dei soggetti (Apple Vision) oppure zona più "saliente"; nil = centro.
    static func focus(of image: CGImage) -> CGRect? {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        if let m = try? SubjectDetector.mask(for: image, at: nil), let b = IU.maskBounds(m), b.width > 4 {
            return b.intersection(full)
        }
        let req = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([req])) != nil,
              let obs = req.results?.first,
              let objs = obs.salientObjects, !objs.isEmpty else { return nil }
        var u = objs[0].boundingBox
        for o in objs.dropFirst() { u = u.union(o.boundingBox) }
        // Vision usa coordinate normalizzate con origine in basso a sinistra, come il documento.
        return CGRect(x: u.minX * full.width, y: u.minY * full.height,
                      width: u.width * full.width, height: u.height * full.height)
    }

    /// Rettangolo di ritaglio con le proporzioni del formato, il più grande possibile, centrato sul soggetto.
    static func cropRect(imageSize s: CGSize, aspect: CGFloat, focus: CGRect?) -> CGRect {
        var w = s.width, h = s.width / aspect
        if h > s.height { h = s.height; w = h * aspect }
        let f = focus ?? CGRect(x: s.width / 2, y: s.height / 2, width: 0, height: 0)
        // Leggermente sopra il centro del soggetto: i volti stanno in alto.
        let cx = f.midX
        let cy = f.midY + f.height * 0.1
        var x = cx - w / 2, y = cy - h / 2
        x = min(max(0, x), s.width - w)
        y = min(max(0, y), s.height - h)
        return CGRect(x: x, y: y, width: w, height: h).integral
    }

    static func render(_ image: CGImage, format: SocialFormat, mode: SocialFitMode,
                       focus: CGRect?, background: RGBAColor) -> CGImage? {
        let W = CGFloat(format.width), H = CGFloat(format.height)
        let target = CGRect(x: 0, y: 0, width: W, height: H)
        let src = CIImage(cgImage: image)
        let iw = CGFloat(image.width), ih = CGFloat(image.height)

        switch mode {
        case .smartCrop:
            let r = cropRect(imageSize: CGSize(width: iw, height: ih), aspect: W / H, focus: focus)
            let s = W / r.width
            let out = src.cropped(to: r)
                .transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
                .transformed(by: CGAffineTransform(scaleX: s, y: s))
            return IU.render(out.clampedToExtent().cropped(to: target), rect: target)

        case .blurBackground, .colorBackground:
            let fit = min(W / iw, H / ih)
            let fw = iw * fit, fh = ih * fit
            let fg = src.transformed(by: CGAffineTransform(scaleX: fit, y: fit))
                .transformed(by: CGAffineTransform(translationX: (W - fw) / 2, y: (H - fh) / 2))
            let bg: CIImage
            if mode == .blurBackground {
                let fill = max(W / iw, H / ih)
                let big = src.transformed(by: CGAffineTransform(scaleX: fill, y: fill))
                let moved = big.transformed(by: CGAffineTransform(translationX: (W - iw * fill) / 2, y: (H - ih * fill) / 2))
                let blurred = moved.clampedToExtent().applyingGaussianBlur(sigma: max(W, H) * 0.03)
                let f = CIFilter.colorControls()
                f.inputImage = blurred
                f.brightness = -0.08
                f.saturation = 1.1
                bg = (f.outputImage ?? blurred).cropped(to: target)
            } else {
                bg = CIImage(color: background.ciColor).cropped(to: target)
            }
            return IU.render(fg.composited(over: bg).cropped(to: target), rect: target)
        }
    }
}
