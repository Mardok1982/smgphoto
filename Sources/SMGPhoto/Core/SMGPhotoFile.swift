import Foundation
import CoreGraphics
import UniformTypeIdentifiers

/// Formato nativo .smgphoto
///
/// Struttura del file (tutto little-endian):
///   8 byte   "SMGPHOTO"
///   4 byte   versione del formato (UInt32)
///   4 byte   lunghezza del manifesto JSON (UInt32)
///   N byte   manifesto JSON (livelli, impostazioni, posizione dei dati)
///   …        dati binari: PNG di ogni livello e di ogni maschera, JPEG di anteprima
enum SMGPhotoFile {
    static let magic: [UInt8] = Array("SMGPHOTO".utf8)
    static let currentVersion: UInt32 = 1
    static let fileExtension = "smgphoto"
    static let utType = UTType(filenameExtension: "smgphoto", conformingTo: .data) ?? .data

    enum FileError: LocalizedError {
        case notSMG, newerVersion, corrupted, encode
        var errorDescription: String? {
            switch self {
            case .notSMG: "Il file non è un documento SMGPhoto."
            case .newerVersion: "Il documento è stato creato con una versione più recente di Foldoki Studio."
            case .corrupted: "Il documento è danneggiato."
            case .encode: "Impossibile salvare uno dei livelli."
            }
        }
    }

    struct BlobRef: Codable { var offset: Int; var length: Int }

    struct LayerRecord: Codable {
        var id: String
        var name: String
        var x: Double
        var y: Double
        var opacity: Double
        var blend: LayerBlendMode
        var visible: Bool
        var locked: Bool
        var maskEnabled: Bool
        var kind: LayerKind
        var text: TextProps?
        var shape: ShapeProps?
        var adjust: AdjustmentSettings
        var effects: LayerEffects
        var image: BlobRef
        var mask: BlobRef?
    }

    struct Manifest: Codable {
        var app = "SMGPhoto"
        var formatVersion = 1
        var width: Int
        var height: Int
        var dpi: Double
        var activeLayer: String?
        var layers: [LayerRecord]
        var preview: BlobRef?
    }

    struct Contents {
        var canvasSize: CGSize
        var dpi: Double
        var layers: [Layer]
        var activeLayerID: UUID?
    }

    // MARK: Scrittura

    static func encode(_ c: Contents, preview: CGImage?) throws -> Data {
        var blobs = Data()
        func add(_ d: Data) -> BlobRef {
            let r = BlobRef(offset: blobs.count, length: d.count)
            blobs.append(d)
            return r
        }
        var records: [LayerRecord] = []
        for l in c.layers {
            guard let png = IU.png(l.image) else { throw FileError.encode }
            let imageRef = add(png)
            var maskRef: BlobRef?
            if let m = l.mask, let mp = IU.png(m) { maskRef = add(mp) }
            records.append(LayerRecord(id: l.id.uuidString, name: l.name, x: l.offset.x, y: l.offset.y,
                                       opacity: l.opacity, blend: l.blendMode, visible: l.visible, locked: l.locked,
                                       maskEnabled: l.maskEnabled, kind: l.kind, text: l.text, shape: l.shape, adjust: l.adjust,
                                       effects: l.effects, image: imageRef, mask: maskRef))
        }
        var previewRef: BlobRef?
        if let p = preview, let jd = IU.jpeg(IU.fit(p, maxDimension: 512), quality: 0.8) { previewRef = add(jd) }

        let manifest = Manifest(width: Int(c.canvasSize.width), height: Int(c.canvasSize.height), dpi: c.dpi,
                                activeLayer: c.activeLayerID?.uuidString, layers: records, preview: previewRef)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = try encoder.encode(manifest)

        var out = Data(magic)
        out.append(le(currentVersion))
        out.append(le(UInt32(json.count)))
        out.append(json)
        out.append(blobs)
        return out
    }

    // MARK: Lettura

    static func decode(_ data: Data) throws -> Contents {
        guard data.count > 16, Array(data.prefix(8)) == magic else { throw FileError.notSMG }
        let version = readU32(data, 8)
        guard version <= currentVersion else { throw FileError.newerVersion }
        let mlen = Int(readU32(data, 12))
        let mStart = data.startIndex + 16
        guard mStart + mlen <= data.endIndex else { throw FileError.corrupted }
        let manifest = try JSONDecoder().decode(Manifest.self, from: data.subdata(in: mStart..<(mStart + mlen)))
        let blobStart = mStart + mlen

        func blob(_ r: BlobRef) -> Data? {
            let s = blobStart + r.offset, e = s + r.length
            guard r.offset >= 0, r.length >= 0, e <= data.endIndex else { return nil }
            return data.subdata(in: s..<e)
        }

        var layers: [Layer] = []
        for rec in manifest.layers {
            guard let d = blob(rec.image), let img = IU.loadImage(data: d) else { throw FileError.corrupted }
            var l = Layer(id: UUID(uuidString: rec.id) ?? UUID(), name: rec.name, image: img,
                          offset: CGPoint(x: rec.x, y: rec.y))
            l.opacity = rec.opacity
            l.blendMode = rec.blend
            l.visible = rec.visible
            l.locked = rec.locked
            l.maskEnabled = rec.maskEnabled
            l.kind = rec.kind
            l.text = rec.text
            l.shape = rec.shape
            l.adjust = rec.adjust
            l.effects = rec.effects
            if let mr = rec.mask, let md = blob(mr) { l.mask = IU.loadMask(data: md) }
            layers.append(l)
        }
        return Contents(canvasSize: CGSize(width: manifest.width, height: manifest.height), dpi: manifest.dpi,
                        layers: layers, activeLayerID: manifest.activeLayer.flatMap { UUID(uuidString: $0) })
    }

    private static func le(_ v: UInt32) -> Data {
        var x = v.littleEndian
        return Data(bytes: &x, count: 4)
    }

    private static func readU32(_ d: Data, _ at: Int) -> UInt32 {
        let s = d.startIndex + at
        return UInt32(d[s]) | UInt32(d[s + 1]) << 8 | UInt32(d[s + 2]) << 16 | UInt32(d[s + 3]) << 24
    }
}
