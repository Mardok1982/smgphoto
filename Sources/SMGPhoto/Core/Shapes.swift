import Foundation
import CoreGraphics
import AppKit

// MARK: - Forme vettoriali (livelli forma, come Photoshop)

enum ShapeKind: String, Codable, CaseIterable, Identifiable {
    case rectangle, ellipse, polygon, star, line
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rectangle: "Rettangolo"
        case .ellipse: "Ellisse"
        case .polygon: "Poligono"
        case .star: "Stella"
        case .line: "Linea"
        }
    }
    var icon: String {
        switch self {
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .polygon: "hexagon"
        case .star: "star"
        case .line: "line.diagonal"
        }
    }
    var hasCorners: Bool { self == .rectangle || self == .polygon || self == .star }
}

/// Stile degli angoli come in Illustrator: arrotondato, arrotondato rovesciato, smussato.
enum CornerStyle: String, Codable, CaseIterable, Identifiable {
    case round, inverted, chamfer
    var id: String { rawValue }
    var title: String {
        switch self {
        case .round: "Arrotondato"
        case .inverted: "Arrotondato rovesciato"
        case .chamfer: "Smussato"
        }
    }
}

enum StrokeAlign: String, Codable, CaseIterable, Identifiable {
    case inside, center, outside
    var id: String { rawValue }
    var title: String {
        switch self {
        case .inside: "Interno"
        case .center: "Centrato"
        case .outside: "Esterno"
        }
    }
}

struct ShapeProps: Codable, Equatable {
    var kind: ShapeKind = .rectangle
    /// Rettangolo della forma (non ruotato), coordinate del documento. Per la linea: inizio (x, y) e spostamento (width, height).
    var x: Double = 0
    var y: Double = 0
    var width: Double = 100
    var height: Double = 100
    var rotation: Double = 0                 // radianti, attorno al centro
    var fillEnabled = true
    var fill = RGBAColor(r: 0.25, g: 0.5, b: 0.95)
    var strokeEnabled = false
    var stroke = RGBAColor.black
    var strokeWidth: Double = 4
    var strokeAlign: StrokeAlign = .inside
    var dashed = false
    var radii: [Double] = [0, 0, 0, 0]       // basso-sx, basso-dx, alto-dx, alto-sx (poligono e stella usano il primo)
    var cornerStyle: CornerStyle = .round
    var sides: Int = 6
    var starInset: Double = 0.5

    var center: CGPoint { CGPoint(x: x + width / 2, y: y + height / 2) }
    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

extension ShapeProps {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ShapeProps()
        self.init(kind: c.v(.kind, d.kind), x: c.v(.x, d.x), y: c.v(.y, d.y), width: c.v(.width, d.width),
                  height: c.v(.height, d.height), rotation: c.v(.rotation, d.rotation),
                  fillEnabled: c.v(.fillEnabled, d.fillEnabled), fill: c.v(.fill, d.fill),
                  strokeEnabled: c.v(.strokeEnabled, d.strokeEnabled), stroke: c.v(.stroke, d.stroke),
                  strokeWidth: c.v(.strokeWidth, d.strokeWidth), strokeAlign: c.v(.strokeAlign, d.strokeAlign),
                  dashed: c.v(.dashed, d.dashed), radii: c.v(.radii, d.radii), cornerStyle: c.v(.cornerStyle, d.cornerStyle),
                  sides: c.v(.sides, d.sides), starInset: c.v(.starInset, d.starInset))
    }
}

enum ShapeRenderer {

    /// Vertici in coordinate locali (centro = 0,0, senza rotazione).
    static func localVertices(_ s: ShapeProps) -> [CGPoint] {
        let w = CGFloat(s.width) / 2, h = CGFloat(s.height) / 2
        switch s.kind {
        case .rectangle:
            return [CGPoint(x: -w, y: -h), CGPoint(x: w, y: -h), CGPoint(x: w, y: h), CGPoint(x: -w, y: h)]
        case .polygon:
            let n = max(3, s.sides)
            return (0..<n).map { i in
                let a = CGFloat.pi / 2 + CGFloat(i) * 2 * .pi / CGFloat(n)
                return CGPoint(x: cos(a) * w, y: sin(a) * h)
            }
        case .star:
            let n = max(3, s.sides)
            let inset = CGFloat(min(0.95, max(0.05, s.starInset)))
            return (0..<(2 * n)).map { i in
                let a = CGFloat.pi / 2 + CGFloat(i) * .pi / CGFloat(n)
                let k: CGFloat = i % 2 == 0 ? 1 : inset
                return CGPoint(x: cos(a) * w * k, y: sin(a) * h * k)
            }
        case .ellipse, .line:
            return []
        }
    }

    static func radius(_ s: ShapeProps, vertex i: Int) -> CGFloat {
        switch s.kind {
        case .rectangle: CGFloat(i < s.radii.count ? s.radii[i] : 0)
        case .star: i % 2 == 0 ? CGFloat(s.radii.first ?? 0) : 0
        default: CGFloat(s.radii.first ?? 0)
        }
    }

    /// Trasformazione da coordinate locali a coordinate del documento.
    static func toDoc(_ s: ShapeProps) -> CGAffineTransform {
        CGAffineTransform(translationX: s.center.x, y: s.center.y).rotated(by: CGFloat(s.rotation))
    }

    /// Percorso della forma in coordinate locali.
    static func localPath(_ s: ShapeProps) -> CGPath {
        switch s.kind {
        case .ellipse:
            return CGPath(ellipseIn: CGRect(x: -s.width / 2, y: -s.height / 2, width: s.width, height: s.height), transform: nil)
        case .line:
            let p = CGMutablePath()
            p.move(to: CGPoint(x: -s.width / 2, y: -s.height / 2))
            p.addLine(to: CGPoint(x: s.width / 2, y: s.height / 2))
            return p
        default:
            let v = localVertices(s)
            return cornerPath(v, radii: v.indices.map { radius(s, vertex: $0) }, style: s.cornerStyle)
        }
    }

    static func docPath(_ s: ShapeProps) -> CGPath {
        var t = toDoc(s)
        return localPath(s).copy(using: &t) ?? localPath(s)
    }

    /// Poligono con angoli arrotondati tangenti ai lati (metodo di Photoshop/Illustrator).
    static func cornerPath(_ pts: [CGPoint], radii: [CGFloat], style: CornerStyle) -> CGPath {
        let path = CGMutablePath()
        let n = pts.count
        guard n >= 3 else { return path }
        func sub(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
        func len(_ a: CGPoint) -> CGFloat { hypot(a.x, a.y) }
        func norm(_ a: CGPoint) -> CGPoint { let l = max(len(a), 0.0001); return CGPoint(x: a.x / l, y: a.y / l) }
        func add(_ v: CGPoint, _ u: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: v.x + u.x * t, y: v.y + u.y * t) }

        for i in 0..<n {
            let p = pts[(i - 1 + n) % n], v = pts[i], nx = pts[(i + 1) % n]
            let r = radii[i]
            let d1 = sub(p, v), d2 = sub(nx, v)
            let u1 = norm(d1), u2 = norm(d2)
            let cosT = max(-1, min(1, u1.x * u2.x + u1.y * u2.y))
            let theta = acos(cosT)
            let maxT = min(len(d1), len(d2)) / 2
            if r <= 0.01 || theta < 0.01 || theta > .pi - 0.01 {
                if i == 0 { path.move(to: v) } else { path.addLine(to: v) }
                continue
            }
            switch style {
            case .round:
                let t = min(r / tan(theta / 2), maxT)
                let rr = t * tan(theta / 2)
                let a = add(v, u1, t)
                if i == 0 { path.move(to: a) } else { path.addLine(to: a) }
                path.addArc(tangent1End: v, tangent2End: add(v, u2, t), radius: rr)
            case .chamfer:
                let t = min(r, maxT)
                let a = add(v, u1, t), b = add(v, u2, t)
                if i == 0 { path.move(to: a) } else { path.addLine(to: a) }
                path.addLine(to: b)
            case .inverted:
                let t = min(r, maxT)
                let a = add(v, u1, t)
                if i == 0 { path.move(to: a) } else { path.addLine(to: a) }
                let start = atan2(u1.y, u1.x), end = atan2(u2.y, u2.x)
                var delta = end - start
                while delta > .pi { delta -= 2 * .pi }
                while delta <= -.pi { delta += 2 * .pi }
                path.addArc(center: v, radius: t, startAngle: start, endAngle: end, clockwise: delta < 0)
            }
        }
        path.closeSubpath()
        return path
    }

    static func padding(_ s: ShapeProps) -> CGFloat {
        guard s.strokeEnabled || s.kind == .line else { return 2 }
        let w = CGFloat(s.strokeWidth)
        if s.kind == .line { return w + 2 }
        switch s.strokeAlign {
        case .inside: return 2
        case .center: return w / 2 + 2
        case .outside: return w + 2
        }
    }

    /// Disegna la forma: immagine e posizione nel documento.
    static func render(_ s: ShapeProps) -> (image: CGImage, origin: CGPoint) {
        let path = docPath(s)
        let pad = padding(s)
        var bounds = path.boundingBoxOfPath.insetBy(dx: -pad, dy: -pad).integral
        if bounds.width < 1 || bounds.height < 1 { bounds = CGRect(x: s.x, y: s.y, width: 1, height: 1) }
        guard let ctx = IU.rgbaContext(width: Int(bounds.width), height: Int(bounds.height)) else {
            return (IU.solidImage(size: CGSize(width: 1, height: 1), color: nil), bounds.origin)
        }
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
        ctx.setLineJoin(.miter)
        ctx.setLineCap(s.kind == .line ? .round : .butt)

        if s.fillEnabled && s.kind != .line {
            ctx.addPath(path)
            ctx.setFillColor(s.fill.cgColor)
            ctx.fillPath()
        }
        if s.strokeEnabled || s.kind == .line {
            let w = CGFloat(max(0.5, s.strokeWidth))
            ctx.setStrokeColor(s.stroke.cgColor)
            if s.dashed { ctx.setLineDash(phase: 0, lengths: [w * 3, w * 2]) }
            ctx.saveGState()
            if s.kind == .line {
                ctx.setLineWidth(w)
            } else {
                switch s.strokeAlign {
                case .center:
                    ctx.setLineWidth(w)
                case .inside:
                    ctx.addPath(path); ctx.clip()
                    ctx.setLineWidth(w * 2)
                case .outside:
                    let outside = CGMutablePath()
                    outside.addRect(bounds.insetBy(dx: -4, dy: -4))
                    outside.addPath(path)
                    ctx.addPath(outside); ctx.clip(using: .evenOdd)
                    ctx.setLineWidth(w * 2)
                }
            }
            ctx.addPath(path)
            ctx.strokePath()
            ctx.restoreGState()
        }
        return (ctx.makeImage() ?? IU.solidImage(size: CGSize(width: 1, height: 1), color: nil), bounds.origin)
    }

    /// Quadrilatero della gabbia (rettangolo della forma ruotato).
    static func quad(_ s: ShapeProps) -> Quad {
        Quad(rect: CGRect(x: -s.width / 2, y: -s.height / 2, width: s.width, height: s.height)).applying(toDoc(s))
    }
}
