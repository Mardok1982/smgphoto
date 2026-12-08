import Foundation
import AppKit
import SwiftUI
import CoreImage

// MARK: - Colore

struct RGBAColor: Codable, Equatable, Hashable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(nsColor: NSColor) {
        let c = nsColor.usingColorSpace(.sRGB) ?? NSColor.black
        self.init(r: Double(c.redComponent), g: Double(c.greenComponent),
                  b: Double(c.blueComponent), a: Double(c.alphaComponent))
    }

    init(color: Color) { self.init(nsColor: NSColor(color)) }

    static let black = RGBAColor(r: 0, g: 0, b: 0)
    static let white = RGBAColor(r: 1, g: 1, b: 1)

    var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
    var ciColor: CIColor { CIColor(cgColor: cgColor) }
}

// MARK: - Metodi di fusione

enum LayerBlendMode: String, Codable, CaseIterable, Identifiable {
    case normal, multiply, screen, overlay, softLight, hardLight, darken, lighten
    case colorDodge, colorBurn, difference, exclusion, hue, saturation, color, luminosity

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: "Normale"
        case .multiply: "Moltiplica"
        case .screen: "Scolora"
        case .overlay: "Sovrapponi"
        case .softLight: "Luce soffusa"
        case .hardLight: "Luce intensa"
        case .darken: "Scurisci"
        case .lighten: "Schiarisci"
        case .colorDodge: "Colore scherma"
        case .colorBurn: "Colore brucia"
        case .difference: "Differenza"
        case .exclusion: "Esclusione"
        case .hue: "Tonalità"
        case .saturation: "Saturazione"
        case .color: "Colore"
        case .luminosity: "Luminosità"
        }
    }

    var ciFilterName: String {
        switch self {
        case .normal: "CISourceOverCompositing"
        case .multiply: "CIMultiplyBlendMode"
        case .screen: "CIScreenBlendMode"
        case .overlay: "CIOverlayBlendMode"
        case .softLight: "CISoftLightBlendMode"
        case .hardLight: "CIHardLightBlendMode"
        case .darken: "CIDarkenBlendMode"
        case .lighten: "CILightenBlendMode"
        case .colorDodge: "CIColorDodgeBlendMode"
        case .colorBurn: "CIColorBurnBlendMode"
        case .difference: "CIDifferenceBlendMode"
        case .exclusion: "CIExclusionBlendMode"
        case .hue: "CIHueBlendMode"
        case .saturation: "CISaturationBlendMode"
        case .color: "CIColorBlendMode"
        case .luminosity: "CILuminosityBlendMode"
        }
    }
}

// MARK: - Regolazioni (non distruttive, per livello)

struct AdjustmentSettings: Codable, Equatable {
    var exposure: Double = 0        // -3 … 3 EV
    var brightness: Double = 0      // -0.5 … 0.5
    var contrast: Double = 1        // 0.5 … 1.5
    var saturation: Double = 1      // 0 … 2
    var vibrance: Double = 0        // -1 … 1
    var temperature: Double = 0     // -100 … 100
    var tint: Double = 0            // -100 … 100
    var hue: Double = 0             // -180 … 180 gradi
    var gamma: Double = 1           // 0.3 … 3
    var highlights: Double = 0      // -1 … 0
    var shadows: Double = 0         // -1 … 1
    var sharpen: Double = 0         // 0 … 2
    var blur: Double = 0            // 0 … 60 px
    var noiseReduction: Double = 0  // 0 … 1
    var vignette: Double = 0        // 0 … 2
    var sepia: Double = 0           // 0 … 1
    var grayscale: Bool = false
    var invert: Bool = false

    var isIdentity: Bool { self == AdjustmentSettings() }
}

// MARK: - Testo

enum TextAlign: String, Codable, CaseIterable, Identifiable {
    case left, center, right, justify
    var id: String { rawValue }
    var title: String {
        switch self {
        case .left: "Allinea a sinistra"
        case .center: "Centra"
        case .right: "Allinea a destra"
        case .justify: "Giustifica"
        }
    }
    var icon: String {
        switch self {
        case .left: "text.alignleft"
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        case .justify: "text.justify"
        }
    }
    var ns: NSTextAlignment {
        switch self {
        case .left: .left
        case .center: .center
        case .right: .right
        case .justify: .justified
        }
    }
}

/// Testo "punto" (boxWidth nil: una riga che cresce) oppure testo in un riquadro che va a capo da solo.
struct TextProps: Codable, Equatable {
    var text: String = "Testo"
    var fontFamily: String = "Helvetica Neue"
    var bold: Bool = true
    var italic: Bool = false
    var fontSize: Double = 72
    var color: RGBAColor = .black
    var align: TextAlign = .left
    var lineSpacing: Double = 1.0      // interlinea (multiplo)
    var tracking: Double = 0           // spaziatura in millesimi di em, come Photoshop
    var boxWidth: Double? = nil
    var boxHeight: Double? = nil

    var isBox: Bool { boxWidth != nil && boxHeight != nil }
}

extension TextProps {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TextProps()
        self.init(text: c.v(.text, d.text), fontFamily: c.v(.fontFamily, d.fontFamily), bold: c.v(.bold, d.bold),
                  italic: c.v(.italic, d.italic), fontSize: c.v(.fontSize, d.fontSize), color: c.v(.color, d.color),
                  align: c.v(.align, d.align), lineSpacing: c.v(.lineSpacing, d.lineSpacing),
                  tracking: c.v(.tracking, d.tracking),
                  boxWidth: (try? c.decodeIfPresent(Double.self, forKey: .boxWidth)) ?? nil,
                  boxHeight: (try? c.decodeIfPresent(Double.self, forKey: .boxHeight)) ?? nil)
    }
}

// MARK: - Livello

enum LayerKind: String, Codable { case raster, text, shape }

/// Coordinate del documento: pixel, origine in basso a sinistra (come Core Graphics).
struct Layer: Identifiable {
    var id = UUID()
    var name: String
    var image: CGImage
    var offset: CGPoint = .zero
    var opacity: Double = 1
    var blendMode: LayerBlendMode = .normal
    var visible = true
    var locked = false
    var mask: CGImage? = nil          // grigio, grande quanto il quadro; bianco = visibile
    var maskEnabled = true
    var adjust = AdjustmentSettings()
    var effects = LayerEffects()
    var kind: LayerKind = .raster
    var text: TextProps? = nil
    var shape: ShapeProps? = nil

    var size: CGSize { CGSize(width: image.width, height: image.height) }
    var frame: CGRect { CGRect(origin: offset, size: size) }
}

// MARK: - Selezione

struct Selection {
    var mask: CGImage       // grigio, grande quanto il quadro; bianco = selezionato
    var outline: CGPath?    // contorno per le "formiche"
    var bounds: CGRect
}

enum SelectionMode: String, CaseIterable, Identifiable {
    case replace, add, subtract, intersect
    var id: String { rawValue }
    var title: String {
        switch self {
        case .replace: "Nuova"
        case .add: "Aggiungi"
        case .subtract: "Sottrai"
        case .intersect: "Interseca"
        }
    }
    var icon: String {
        switch self {
        case .replace: "square"
        case .add: "plus.square"
        case .subtract: "minus.square"
        case .intersect: "square.on.square.intersection.dashed"
        }
    }
}

// MARK: - Strumenti

enum Tool: String, CaseIterable, Identifiable {
    case move, marquee, ellipse, lasso, polyLasso, subject
    case brush, maskBrush, eraser, gradient, fill
    case shape, text, eyedropper, crop
    case hand, zoom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .move: "Sposta"
        case .marquee: "Selezione rettangolare"
        case .ellipse: "Selezione ellittica"
        case .lasso: "Lazo"
        case .polyLasso: "Lazo poligonale"
        case .shape: "Forme"
        case .subject: "Selezione soggetto (AI)"
        case .brush: "Pennello"
        case .maskBrush: "Pennello maschera"
        case .eraser: "Gomma"
        case .gradient: "Sfumatura"
        case .fill: "Secchiello"
        case .eyedropper: "Contagocce"
        case .text: "Testo"
        case .crop: "Taglierina"
        case .hand: "Mano"
        case .zoom: "Zoom"
        }
    }

    var icon: String {
        switch self {
        case .move: "arrow.up.and.down.and.arrow.left.and.right"
        case .marquee: "rectangle.dashed"
        case .ellipse: "circle.dashed"
        case .lasso: "lasso"
        case .polyLasso: "point.3.connected.trianglepath.dotted"
        case .shape: "square.on.circle"
        case .subject: "person.crop.rectangle"
        case .brush: "paintbrush.pointed"
        case .maskBrush: "theatermask.and.paintbrush"
        case .eraser: "eraser"
        case .gradient: "circle.lefthalf.filled"
        case .fill: "drop.fill"
        case .eyedropper: "eyedropper"
        case .text: "textformat"
        case .crop: "crop"
        case .hand: "hand.raised"
        case .zoom: "magnifyingglass"
        }
    }

    var shortcut: Character {
        switch self {
        case .move: "v"
        case .marquee: "m"
        case .ellipse: "o"
        case .lasso: "l"
        case .polyLasso: "y"
        case .shape: "u"
        case .subject: "w"
        case .brush: "b"
        case .maskBrush: "q"
        case .eraser: "e"
        case .gradient: "g"
        case .fill: "k"
        case .eyedropper: "i"
        case .text: "t"
        case .crop: "c"
        case .hand: "h"
        case .zoom: "z"
        }
    }

    /// Mette un divisore nella barra degli strumenti dopo questo strumento.
    var groupEnd: Bool { [.subject, .fill, .crop].contains(self) }
    var isSelectionTool: Bool { [.marquee, .ellipse, .lasso, .polyLasso, .subject].contains(self) }
    var usesBrush: Bool { self == .brush || self == .eraser || self == .maskBrush }
}

// MARK: - Varie

enum SheetKind: String, Identifiable {
    case newDocument, imageSize, canvasSize, export, transform, upscale, social
    var id: String { rawValue }
}

enum SideTab: String, CaseIterable, Identifiable {
    case adjust, effects, ai
    var id: String { rawValue }
    var title: String {
        switch self {
        case .adjust: "Regola"
        case .effects: "Effetti"
        case .ai: "AI"
        }
    }
}

enum CanvasTransform { case rotateCW, rotateCCW, rotate180, flipH, flipV }

enum UpscaleMethod: String, CaseIterable, Identifiable {
    case localAI, classic, ai
    var id: String { rawValue }
    var title: String {
        switch self {
        case .localAI: "AI sul Mac · Real-ESRGAN (gratis)"
        case .classic: "Classico (Lanczos)"
        case .ai: "AI ChatGPT (API a pagamento)"
        }
    }
}

enum ViewCommand { case fit, actual, zoomIn, zoomOut, beginTransform, commitTransform, cancelTransform }

/// Informazioni che cambiano spesso (cursore, zoom): separate dal documento
/// per non ridisegnare tutta l'interfaccia a ogni movimento del mouse.
final class StatusInfo: ObservableObject {
    @Published var cursor: CGPoint?
    @Published var zoom: CGFloat = 1
}
