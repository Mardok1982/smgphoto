import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable {
    case png, jpeg, tiff
    var id: String { rawValue }
    var title: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .tiff: "TIFF"
        }
    }
    var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .tiff: .tiff
        }
    }
    var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .tiff: "tif"
        }
    }
    var supportsCMYK: Bool { self != .png }
    var supportsAlpha: Bool { self != .jpeg }
}

enum ExportColorMode: String, CaseIterable, Identifiable {
    case rgb, cmyk
    var id: String { rawValue }
    var title: String { self == .rgb ? "RGB" : "CMYK" }
}

enum RGBProfile: String, CaseIterable, Identifiable {
    case sRGB, displayP3, adobeRGB
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sRGB: "sRGB (web, schermi)"
        case .displayP3: "Display P3 (Apple)"
        case .adobeRGB: "Adobe RGB (1998)"
        }
    }
    var colorSpace: CGColorSpace {
        switch self {
        case .sRGB: CGColorSpace(name: CGColorSpace.sRGB)!
        case .displayP3: CGColorSpace(name: CGColorSpace.displayP3)!
        case .adobeRGB: CGColorSpace(name: CGColorSpace.adobeRGB1998)!
        }
    }
}

enum RenderIntent: String, CaseIterable, Identifiable {
    case perceptual, relative
    var id: String { rawValue }
    var title: String { self == .perceptual ? "Percettivo" : "Colorimetrico relativo" }
    var cg: CGColorRenderingIntent { self == .perceptual ? .perceptual : .relativeColorimetric }
}

struct ExportOptions {
    var format: ExportFormat = .png
    var colorMode: ExportColorMode = .rgb
    var rgbProfile: RGBProfile = .sRGB
    var cmykProfileURL: URL? = nil     // nil = CMYK generico di macOS
    var quality: Double = 0.92
    var dpi: Double = 300
    var intent: RenderIntent = .perceptual
}

struct ColorProfileEntry: Identifiable, Hashable {
    var name: String
    var url: URL?
    var id: String { url?.path ?? "generic" }
}

enum ColorProfiles {
    /// Profili CMYK installati sul Mac (inclusi quelli di Adobe, se presenti).
    static func installedCMYK() -> [ColorProfileEntry] {
        var dirs = [
            "/System/Library/ColorSync/Profiles",
            "/Library/ColorSync/Profiles",
            "/Library/Application Support/Adobe/Color/Profiles",
            "/Library/Application Support/Adobe/Color/Profiles/Recommended"
        ].map { URL(fileURLWithPath: $0) }
        dirs.append(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/ColorSync/Profiles"))
        var result: [ColorProfileEntry] = []
        var seen = Set<String>()
        for dir in dirs {
            guard let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in en {
                let ext = url.pathExtension.lowercased()
                guard ext == "icc" || ext == "icm", !seen.contains(url.lastPathComponent) else { continue }
                guard let data = try? Data(contentsOf: url),
                      let cs = CGColorSpace(iccData: data as CFData), cs.model == .cmyk else { continue }
                seen.insert(url.lastPathComponent)
                result.append(ColorProfileEntry(name: url.deletingPathExtension().lastPathComponent, url: url))
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

enum Exporter {
    enum ExportError: LocalizedError {
        case profile, convert, write
        var errorDescription: String? {
            switch self {
            case .profile: "Il profilo colore scelto non è un profilo CMYK valido."
            case .convert: "Conversione colore non riuscita."
            case .write: "Impossibile scrivere il file."
            }
        }
    }

    static func cmykSpace(_ url: URL?) throws -> CGColorSpace {
        guard let url else { return CGColorSpace(name: CGColorSpace.genericCMYK)! }
        guard let data = try? Data(contentsOf: url),
              let cs = CGColorSpace(iccData: data as CFData), cs.model == .cmyk else { throw ExportError.profile }
        return cs
    }

    static func export(_ composite: CGImage, options o: ExportOptions, to url: URL) throws {
        let image: CGImage
        switch o.colorMode {
        case .rgb:
            image = try convertRGB(composite, to: o.rgbProfile.colorSpace,
                                   keepAlpha: o.format.supportsAlpha, intent: o.intent.cg)
        case .cmyk:
            image = try convertCMYK(composite, to: try cmykSpace(o.cmykProfileURL), intent: o.intent.cg)
        }
        var props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: o.dpi,
            kCGImagePropertyDPIHeight: o.dpi
        ]
        if o.format == .jpeg { props[kCGImageDestinationLossyCompressionQuality] = o.quality }
        if o.format == .tiff { props[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5] } // LZW
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, o.format.utType.identifier as CFString, 1, nil)
        else { throw ExportError.write }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ExportError.write }
    }

    static func convertRGB(_ img: CGImage, to space: CGColorSpace, keepAlpha: Bool, intent: CGColorRenderingIntent) throws -> CGImage {
        let info = keepAlpha ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: info.rawValue) else { throw ExportError.convert }
        let r = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        if !keepAlpha {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(r)
        }
        ctx.setRenderingIntent(intent)
        ctx.draw(img, in: r)
        guard let out = ctx.makeImage() else { throw ExportError.convert }
        return out
    }

    /// Conversione RGB → CMYK con ColorSync (la trasparenza viene appiattita su bianco).
    static func convertCMYK(_ img: CGImage, to space: CGColorSpace, intent: CGColorRenderingIntent) throws -> CGImage {
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw ExportError.convert }
        let r = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        ctx.setRenderingIntent(intent)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(r)
        ctx.draw(img, in: r)
        guard let out = ctx.makeImage() else { throw ExportError.convert }
        return out
    }
}
