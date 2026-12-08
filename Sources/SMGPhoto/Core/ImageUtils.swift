import Foundation
import AppKit
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Funzioni di base per immagini e maschere.
/// Tutte le coordinate sono in pixel con origine in basso a sinistra.
enum IU {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let gray = CGColorSpaceCreateDeviceGray()
    static let context = CIContext(options: [.cacheIntermediates: false])
    /// Contesto senza gestione colore: per le maschere i valori passano così come sono.
    static let maskContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    // MARK: Contesti

    static func rgbaContext(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: max(1, width), height: max(1, height), bitsPerComponent: 8,
                  bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    static func grayContext(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: max(1, width), height: max(1, height), bitsPerComponent: 8,
                  bytesPerRow: 0, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue)
    }

    static func solidImage(size: CGSize, color: CGColor?) -> CGImage {
        let w = max(1, Int(size.width.rounded())), h = max(1, Int(size.height.rounded()))
        let ctx = rgbaContext(width: w, height: h)!
        if let color {
            ctx.setFillColor(color)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
        return ctx.makeImage()!
    }

    /// Converte qualsiasi immagine in RGBA 8 bit sRGB (formato di lavoro).
    static func normalize(_ image: CGImage) -> CGImage? {
        guard let ctx = rgbaContext(width: image.width, height: image.height) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    // MARK: Lettura / scrittura

    static func loadImage(url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return loadImage(source: src)
    }

    static func loadImage(data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return loadImage(source: src)
    }

    static func loadImage(source: CGImageSource) -> CGImage? {
        guard CGImageSourceGetCount(source) > 0 else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        var raw: CGImage?
        if w > 0 && h > 0 {
            // La "miniatura" a dimensione piena applica l'orientamento EXIF.
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(w, h),
                kCGImageSourceShouldCacheImmediately: true
            ]
            raw = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
        }
        if raw == nil { raw = CGImageSourceCreateImageAtIndex(source, 0, nil) }
        guard let raw else { return nil }
        return normalize(raw)
    }

    static func dpi(of url: URL) -> Double? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let d = props[kCGImagePropertyDPIWidth] as? NSNumber else { return nil }
        return d.doubleValue
    }

    static func loadMask(data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let ctx = grayContext(width: img.width, height: img.height) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    static func encode(_ image: CGImage, type: UTType, properties: [CFString: Any] = [:]) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, properties as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    static func png(_ image: CGImage) -> Data? { encode(image, type: .png) }

    static func jpeg(_ image: CGImage, quality: Double = 0.85) -> Data? {
        encode(flattenOnWhite(image) ?? image, type: .jpeg,
               properties: [kCGImageDestinationLossyCompressionQuality: quality])
    }

    static func flattenOnWhite(_ image: CGImage) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: sRGB,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let r = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(r)
        ctx.draw(image, in: r)
        return ctx.makeImage()
    }

    // MARK: Ridimensionamento

    static func resampleCG(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let ctx = rgbaContext(width: width, height: height) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    static func resampleLanczos(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        let w = max(1, width), h = max(1, height)
        let sy = CGFloat(h) / CGFloat(image.height)
        let sx = CGFloat(w) / CGFloat(image.width)
        let f = CIFilter.lanczosScaleTransform()
        f.inputImage = CIImage(cgImage: image).clampedToExtent()
        f.scale = Float(sy)
        f.aspectRatio = Float(sx / sy)
        if let out = f.outputImage, let r = render(out, rect: CGRect(x: 0, y: 0, width: w, height: h)) {
            return r
        }
        return resampleCG(image, width: w, height: h)
    }

    static func fit(_ image: CGImage, maxDimension: Int) -> CGImage {
        let m = max(image.width, image.height)
        guard m > maxDimension else { return image }
        let s = Double(maxDimension) / Double(m)
        return resampleCG(image, width: max(1, Int(Double(image.width) * s)),
                          height: max(1, Int(Double(image.height) * s))) ?? image
    }

    static func thumbnail(_ image: CGImage, maxSize: Int = 80) -> CGImage { fit(image, maxDimension: maxSize) }

    // MARK: Core Image

    static func render(_ image: CIImage, rect: CGRect) -> CGImage? {
        let r = rect.integral
        guard r.width >= 1, r.height >= 1 else { return nil }
        return context.createCGImage(image, from: r, format: .RGBA8, colorSpace: sRGB)
    }

    /// Rende una maschera CI (senza gestione colore) in un'immagine grigia.
    static func renderMask(_ image: CIImage, rect: CGRect) -> CGImage? {
        let r = rect.integral
        guard r.width >= 1, r.height >= 1 else { return nil }
        if let g = maskContext.createCGImage(image, from: r, format: .L8, colorSpace: gray) { return g }
        // Ripiego: RGBA e poi canale rosso.
        guard let rgba = maskContext.createCGImage(image, from: r, format: .RGBA8, colorSpace: sRGB) else { return nil }
        let w = rgba.width, h = rgba.height
        guard let src = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let dst = grayContext(width: w, height: h) else { return nil }
        src.draw(rgba, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let sp = src.data?.bindMemory(to: UInt8.self, capacity: w * h * 4),
              let dp = dst.data?.bindMemory(to: UInt8.self, capacity: dst.bytesPerRow * h) else { return nil }
        let dbpr = dst.bytesPerRow
        for y in 0..<h {
            for x in 0..<w { dp[y * dbpr + x] = sp[(y * w + x) * 4] }
        }
        return dst.makeImage()
    }

    static func maskCI(_ mask: CGImage) -> CIImage {
        CIImage(cgImage: mask, options: [.colorSpace: NSNull()])
    }

    // MARK: Maschere

    static func maskImage(from path: CGPath, size: CGSize) -> CGImage? {
        let w = Int(size.width.rounded()), h = Int(size.height.rounded())
        guard let ctx = grayContext(width: w, height: h) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.addPath(path)
        ctx.fillPath()
        return ctx.makeImage()
    }

    static func fullMask(size: CGSize, value: CGFloat = 1) -> CGImage? {
        let w = Int(size.width.rounded()), h = Int(size.height.rounded())
        guard let ctx = grayContext(width: w, height: h) else { return nil }
        ctx.setFillColor(gray: value, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    static func invert(_ m: CGImage) -> CGImage? {
        guard let ctx = grayContext(width: m.width, height: m.height) else { return nil }
        let r = CGRect(x: 0, y: 0, width: m.width, height: m.height)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(r)
        ctx.setBlendMode(.difference)
        ctx.draw(m, in: r)
        return ctx.makeImage()
    }

    static func combine(_ a: CGImage, _ b: CGImage, mode: SelectionMode) -> CGImage? {
        if mode == .replace { return b }
        guard let ctx = grayContext(width: a.width, height: a.height) else { return nil }
        let r = CGRect(x: 0, y: 0, width: a.width, height: a.height)
        ctx.draw(a, in: r)
        switch mode {
        case .replace: break
        case .add:
            ctx.setBlendMode(.lighten); ctx.draw(b, in: r)
        case .intersect:
            ctx.setBlendMode(.darken); ctx.draw(b, in: r)
        case .subtract:
            guard let inv = invert(b) else { return nil }
            ctx.setBlendMode(.darken); ctx.draw(inv, in: r)
        }
        return ctx.makeImage()
    }

    static func feather(_ m: CGImage, radius: Double) -> CGImage? {
        guard radius > 0 else { return m }
        let ci = maskCI(m)
        let blurred = ci.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: ci.extent)
        return renderMask(blurred, rect: ci.extent)
    }

    /// Ridisegna una maschera su un nuovo quadro (taglio, spostamento, ridimensionamento).
    static func reframeMask(_ m: CGImage, newSize: CGSize, offset: CGPoint, scaleX: CGFloat = 1, scaleY: CGFloat = 1) -> CGImage? {
        let w = Int(newSize.width.rounded()), h = Int(newSize.height.rounded())
        guard let ctx = grayContext(width: w, height: h) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.draw(m, in: CGRect(x: offset.x, y: offset.y,
                               width: CGFloat(m.width) * scaleX, height: CGFloat(m.height) * scaleY))
        return ctx.makeImage()
    }

    static func resampleMask(_ m: CGImage, width: Int, height: Int) -> CGImage? {
        reframeMask(m, newSize: CGSize(width: width, height: height), offset: .zero,
                    scaleX: CGFloat(width) / CGFloat(m.width), scaleY: CGFloat(height) / CGFloat(m.height))
    }

    /// Rettangolo occupato dalla maschera (valori > soglia). Calcolato su una copia ridotta.
    static func maskBounds(_ m: CGImage) -> CGRect? {
        let maxDim = 1024
        let s = min(1, Double(maxDim) / Double(max(m.width, m.height)))
        let w = max(1, Int(Double(m.width) * s)), h = max(1, Int(Double(m.height) * s))
        guard let ctx = grayContext(width: w, height: h) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(m, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        let bpr = ctx.bytesPerRow
        let p = data.bindMemory(to: UInt8.self, capacity: bpr * h)
        var minX = w, maxX = -1, minRow = h, maxRow = -1
        for row in 0..<h {
            let rp = p + row * bpr
            var first = -1
            for x in 0..<w where rp[x] > 2 { first = x; break }
            if first < 0 { continue }
            var last = first
            var x = w - 1
            while x > first { if rp[x] > 2 { last = x; break }; x -= 1 }
            minX = min(minX, first); maxX = max(maxX, last)
            minRow = min(minRow, row); maxRow = max(maxRow, row)
        }
        guard maxX >= 0 else { return nil }
        let inv = 1 / s
        let x0 = floor(Double(minX) * inv) - 1
        let x1 = ceil(Double(maxX + 1) * inv) + 1
        let y0 = floor(Double(h - 1 - maxRow) * inv) - 1
        let y1 = ceil(Double(h - minRow) * inv) + 1
        let full = CGRect(x: 0, y: 0, width: m.width, height: m.height)
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0).intersection(full)
    }

    private static let alphaLock = NSLock()
    private static var alphaCache: [ObjectIdentifier: (src: CGImage, rect: CGRect?)] = [:]

    /// Rettangolo dei pixel non trasparenti (coordinate dell'immagine, origine in basso a sinistra).
    static func alphaBounds(_ img: CGImage) -> CGRect? {
        let key = ObjectIdentifier(img)
        alphaLock.lock()
        if let c = alphaCache[key], c.src === img { alphaLock.unlock(); return c.rect }
        alphaLock.unlock()
        let maxDim = 1024
        let s = min(1, Double(maxDim) / Double(max(img.width, img.height)))
        let w = max(1, Int(Double(img.width) * s)), h = max(1, Int(Double(img.height) * s))
        var result: CGRect?
        if let ctx = rgbaContext(width: w, height: h) {
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            if let data = ctx.data {
                let bpr = ctx.bytesPerRow
                let p = data.bindMemory(to: UInt8.self, capacity: bpr * h)
                var minX = w, maxX = -1, minRow = h, maxRow = -1
                for row in 0..<h {
                    let rp = p + row * bpr
                    var first = -1
                    for x in 0..<w where rp[x * 4 + 3] > 2 { first = x; break }
                    if first < 0 { continue }
                    var last = first
                    var x = w - 1
                    while x > first { if rp[x * 4 + 3] > 2 { last = x; break }; x -= 1 }
                    minX = min(minX, first); maxX = max(maxX, last)
                    minRow = min(minRow, row); maxRow = max(maxRow, row)
                }
                if maxX >= 0 {
                    let inv = 1 / s
                    let full = CGRect(x: 0, y: 0, width: img.width, height: img.height)
                    let x0 = floor(Double(minX) * inv), x1 = ceil(Double(maxX + 1) * inv)
                    let y0 = floor(Double(h - 1 - maxRow) * inv), y1 = ceil(Double(h - minRow) * inv)
                    result = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0).intersection(full)
                }
            }
        }
        alphaLock.lock()
        if alphaCache.count > 200 { alphaCache.removeAll() }
        alphaCache[key] = (img, result)
        alphaLock.unlock()
        return result
    }

    /// Maschera del secchiello: pixel simili al punto di partenza (entro la tolleranza 0…255).
    static func floodMask(_ img: CGImage, seed: CGPoint, tolerance: Int, contiguous: Bool) -> CGImage? {
        let w = img.width, h = img.height
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let gctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                   space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let sp = ctx.data?.bindMemory(to: UInt8.self, capacity: w * h * 4),
              let op = gctx.data?.bindMemory(to: UInt8.self, capacity: w * h) else { return nil }
        memset(op, 0, w * h)
        let sx = min(w - 1, max(0, Int(seed.x))), sy = min(h - 1, max(0, h - 1 - Int(seed.y)))   // riga dall'alto
        let s0 = (sy * w + sx) * 4
        let r0 = Int(sp[s0]), g0 = Int(sp[s0 + 1]), b0 = Int(sp[s0 + 2]), a0 = Int(sp[s0 + 3])
        let tol = max(0, min(255, tolerance))
        @inline(__always) func match(_ i: Int) -> Bool {
            let o = i * 4
            return abs(Int(sp[o]) - r0) <= tol && abs(Int(sp[o + 1]) - g0) <= tol &&
                   abs(Int(sp[o + 2]) - b0) <= tol && abs(Int(sp[o + 3]) - a0) <= tol
        }
        if !contiguous {
            for i in 0..<(w * h) where match(i) { op[i] = 255 }
        } else {
            // Riempimento a scansione di righe (veloce anche su immagini grandi).
            var stack: [(Int, Int)] = [(sx, sy)]
            while let item = stack.popLast() {
                let (x0, y) = item
                let row = y * w
                if op[row + x0] != 0 || !match(row + x0) { continue }
                var x1 = x0
                while x1 > 0 && op[row + x1 - 1] == 0 && match(row + x1 - 1) { x1 -= 1 }
                var x2 = x0
                while x2 < w - 1 && op[row + x2 + 1] == 0 && match(row + x2 + 1) { x2 += 1 }
                for x in x1...x2 { op[row + x] = 255 }
                for ny in [y - 1, y + 1] where ny >= 0 && ny < h {
                    let nrow = ny * w
                    var x = x1
                    while x <= x2 {
                        if op[nrow + x] == 0 && match(nrow + x) {
                            stack.append((x, ny))
                            while x <= x2 && op[nrow + x] == 0 && match(nrow + x) { x += 1 }
                        }
                        x += 1
                    }
                }
            }
        }
        return gctx.makeImage()
    }

    /// Contorno della maschera (per le "formiche marcianti") con Apple Vision.
    static func outline(for mask: CGImage) -> CGPath? {
        let req = VNDetectContoursRequest()
        req.contrastAdjustment = 1.0
        req.detectsDarkOnLight = false
        req.maximumImageDimension = 1024
        let handler = VNImageRequestHandler(cgImage: mask, options: [:])
        do { try handler.perform([req]) } catch { return nil }
        guard let obs = req.results?.first else { return nil }
        var t = CGAffineTransform(scaleX: CGFloat(mask.width), y: CGFloat(mask.height))
        return obs.normalizedPath.copy(using: &t)
    }

    /// Maschera nel formato richiesto da OpenAI: trasparente dove l'AI deve intervenire.
    static func openAIEditMask(from mask: CGImage) -> CGImage? {
        let w = mask.width, h = mask.height
        guard let ctx = rgbaContext(width: w, height: h) else { return nil }
        let r = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(r)
        ctx.clip(to: r, mask: mask)
        ctx.clear(r)
        return ctx.makeImage()
    }

    // MARK: Ritagli e campionamento

    /// Ritaglia con un rettangolo in coordinate con origine in basso a sinistra.
    static func crop(_ image: CGImage, to r: CGRect) -> CGImage? {
        let flipped = CGRect(x: r.minX, y: CGFloat(image.height) - r.maxY, width: r.width, height: r.height).integral
        return image.cropping(to: flipped)
    }

    static func sample(_ image: CGImage, at p: CGPoint) -> RGBAColor? {
        let x = Int(p.x.rounded(.down)), y = Int(p.y.rounded(.down))
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: -CGFloat(x), y: -CGFloat(y), width: CGFloat(image.width), height: CGFloat(image.height)))
            return true
        }
        guard ok else { return nil }
        let a = Double(px[3]) / 255
        guard a > 0 else { return nil }
        return RGBAColor(r: min(1, Double(px[0]) / 255 / a), g: min(1, Double(px[1]) / 255 / a),
                         b: min(1, Double(px[2]) / 255 / a), a: 1)
    }
}
