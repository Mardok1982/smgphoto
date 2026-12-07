import Foundation
import CoreML
import CoreImage
import CoreGraphics

/// Upscaling AI sul Mac con Real-ESRGAN (Core ML): gratis, senza internet.
/// L'immagine viene elaborata a tasselli 256×256 (sovrapposti di 16 px per evitare cuciture).
enum LocalUpscaler {
    enum Quality: String, CaseIterable, Identifiable {
        case high = "RealESRGAN_x4plus"
        case fast = "realesr-general-x4v3"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .high: "Massima qualità (foto)"
            case .fast: "Veloce"
            }
        }
    }

    static let tile = 256
    static let pad = 16
    static let modelScale = 4

    static func modelURL(_ q: Quality) -> URL? {
        Bundle.main.url(forResource: q.rawValue, withExtension: "mlmodelc")
    }

    static var isAvailable: Bool { Quality.allCases.contains { modelURL($0) != nil } }

    private static let lock = NSLock()
    private static var cache: [Quality: MLModel] = [:]

    private static func model(_ q: Quality) throws -> MLModel {
        lock.lock(); defer { lock.unlock() }
        if let m = cache[q] { return m }
        guard let url = modelURL(q) else {
            throw AIError("Il modello di upscaling non è incluso: usa l'app compilata (scripts/build_app.sh) e non l'avvio da Xcode.")
        }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let m = try MLModel(contentsOf: url, configuration: config)
        cache[q] = m
        return m
    }

    /// Ingrandisce `image` di `factor` (fino a 4×).
    static func upscale(_ image: CGImage, factor: Double, quality: Quality,
                        progress: @escaping (Double) -> Void) throws -> CGImage {
        let model = try model(quality)
        guard let constraint = model.modelDescription.inputDescriptionsByName["input"]?.imageConstraint else {
            throw AIError("Modello di upscaling non valido.")
        }
        let f = min(4, max(1, factor))
        let W = image.width, H = image.height
        let outW = Int((Double(W) * f).rounded()), outH = Int((Double(H) * f).rounded())
        guard outW * outH <= 250_000_000 else { throw AIError("Il risultato sarebbe troppo grande per la memoria.") }
        guard let out = IU.rgbaContext(width: outW, height: outH) else { throw AIError("Memoria insufficiente.") }
        out.interpolationQuality = .high

        let k = CGFloat(f) / CGFloat(modelScale)   // da uscita del modello (4×) al fattore scelto
        let step = tile - 2 * pad
        let src = CIImage(cgImage: image)
        // Il modello lavora su RGB opaco; la trasparenza viene ingrandita a parte.
        let opaque = src.composited(over: CIImage(color: CIColor.black)).clampedToExtent()

        let tilesX = Int(ceil(Double(W) / Double(step)))
        let tilesY = Int(ceil(Double(H) / Double(step)))
        let total = Double(tilesX * tilesY)
        var done = 0.0

        for ty in 0..<tilesY {
            for tx in 0..<tilesX {
                let x0 = tx * step, y0 = ty * step
                let w = min(step, W - x0), h = min(step, H - y0)
                let inRect = CGRect(x: x0 - pad, y: y0 - pad, width: tile, height: tile)
                guard let tileImg = IU.render(opaque, rect: inRect) else { continue }
                let fv = try MLFeatureValue(cgImage: tileImg, constraint: constraint, options: nil)
                let res = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["input": fv]))
                guard let pb = res.featureValue(for: "output")?.imageBufferValue else {
                    throw AIError("Il modello non ha restituito un'immagine.")
                }
                let s = CGFloat(modelScale)
                let inner = CGRect(x: CGFloat(pad) * s, y: CGFloat(pad) * s, width: CGFloat(w) * s, height: CGFloat(h) * s)
                let piece = CIImage(cvPixelBuffer: pb)
                    .cropped(to: inner)
                    .transformed(by: CGAffineTransform(translationX: -inner.minX, y: -inner.minY))
                    .transformed(by: CGAffineTransform(scaleX: k, y: k))
                let pw = ceil(CGFloat(w) * s * k), ph = ceil(CGFloat(h) * s * k)
                if let pieceImg = IU.render(piece.clampedToExtent(), rect: CGRect(x: 0, y: 0, width: pw, height: ph)) {
                    out.draw(pieceImg, in: CGRect(x: floor(CGFloat(x0) * s * k), y: floor(CGFloat(y0) * s * k),
                                                  width: pw, height: ph))
                }
                done += 1
                progress(done / total)
            }
        }
        guard let rgb = out.makeImage() else { throw AIError("Upscaling non riuscito.") }

        // Trasparenza: canale alfa ingrandito con Lanczos.
        guard let alphaSrc = IU.resampleLanczos(image, width: outW, height: outH) else { return rgb }
        let f2 = CIFilter(name: "CIBlendWithAlphaMask")!
        f2.setValue(CIImage(cgImage: rgb), forKey: kCIInputImageKey)
        f2.setValue(CIImage.empty(), forKey: kCIInputBackgroundImageKey)
        f2.setValue(CIImage(cgImage: alphaSrc), forKey: kCIInputMaskImageKey)
        guard let masked = f2.outputImage else { return rgb }
        return IU.render(masked, rect: CGRect(x: 0, y: 0, width: outW, height: outH)) ?? rgb
    }
}
