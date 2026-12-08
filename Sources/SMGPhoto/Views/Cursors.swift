import SwiftUI
import AppKit

/// Cursori personalizzati (ridimensiona in diagonale, ruota, sposta) disegnati dai simboli di sistema.
enum Cursors {
    static func symbol(_ name: String, size: CGFloat = 15) -> NSCursor {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return .crosshair }
        let side = size + 10
        let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .bold)
        let white = base.withSymbolConfiguration(cfg.applying(NSImage.SymbolConfiguration(paletteColors: [.white])))
        let black = base.withSymbolConfiguration(cfg.applying(NSImage.SymbolConfiguration(paletteColors: [.black])))
        let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
            let inner = r.insetBy(dx: 5, dy: 5)
            // alone bianco per vederlo anche sui fondi scuri
            for dx in [-1.5, 0, 1.5] { for dy in [-1.5, 0, 1.5] { white?.draw(in: inner.offsetBy(dx: dx, dy: dy)) } }
            black?.draw(in: inner)
            return true
        }
        return NSCursor(image: img, hotSpot: NSPoint(x: side / 2, y: side / 2))
    }

    static let resizeDiagonalUp = symbol("arrow.down.left.and.arrow.up.right")     // ↙↗ (basso-sx / alto-dx)
    static let resizeDiagonalDown = symbol("arrow.up.left.and.arrow.down.right")   // ↖↘ (alto-sx / basso-dx)
    static let rotate = symbol("arrow.clockwise")
    static let move = symbol("arrow.up.and.down.and.arrow.left.and.right")

    /// Cursore per la maniglia: 0 bs, 1 bd, 2 ad, 3 as, 4 basso, 5 destra, 6 alto, 7 sinistra.
    static func forHandle(_ h: Int) -> NSCursor {
        switch h {
        case 0, 2: resizeDiagonalUp
        case 1, 3: resizeDiagonalDown
        case 4, 6: .resizeUpDown
        default: .resizeLeftRight
        }
    }
}

/// Pulsanti con "rollover": si illuminano al passaggio del mouse e mostrano la manina.
struct FoldokiButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { StyledBody(configuration: configuration) }

    private struct StyledBody: View {
        let configuration: Configuration
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.controlSize) private var size

        var body: some View {
            let small = size == .small || size == .mini
            configuration.label
                .padding(.horizontal, small ? 8 : 11)
                .padding(.vertical, small ? 3 : 5)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.30 : hover ? 0.20 : 0.10)))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .stroke(hover ? Color.accentColor.opacity(0.8) : Color.white.opacity(0.15), lineWidth: hover ? 1 : 0.5))
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Rectangle())
                .animation(.easeOut(duration: 0.12), value: hover)
                .onHover { inside in
                    hover = inside && enabled
                    (inside && enabled ? NSCursor.pointingHand : NSCursor.arrow).set()
                }
        }
    }
}

extension View {
    /// Manina (e leggera evidenziazione) al passaggio del mouse, per pulsanti e righe cliccabili.
    func hoverHand(highlight: Bool = true, corner: CGFloat = 6) -> some View { modifier(HoverHand(highlight: highlight, corner: corner)) }
}

private struct HoverHand: ViewModifier {
    let highlight: Bool
    let corner: CGFloat
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .background(highlight && hover ? RoundedRectangle(cornerRadius: corner).fill(Color.white.opacity(0.10)) : nil)
            .onHover { inside in
                hover = inside
                (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
            }
    }
}
