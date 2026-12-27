import SwiftUI

/// Immer dieselben „zufälligen" Zahlen zwischen 0 und 1, damit nichts flackert.
func noise(_ index: Int) -> CGFloat {
    let value = sin(Double(index) * 12.9898) * 43758.5453
    return CGFloat(value - value.rounded(.down))
}

/// Parallelogramm, wie bei Einblendungen in Anime.
struct SlantedShape: Shape {
    func path(in rect: CGRect) -> Path {
        let slant = min(rect.height * 0.32, rect.width / 4)
        return Path(closed: [
            CGPoint(x: rect.minX + slant, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX - slant, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
        ])
    }
}

/// Rechteck mit zwei abgeschnittenen Ecken.
struct CutCornerShape: Shape {
    let cut: CGFloat

    func path(in rect: CGRect) -> Path {
        let cut = min(cut, rect.width / 3, rect.height / 3)
        return Path(closed: [
            CGPoint(x: rect.minX + cut, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY - cut), CGPoint(x: rect.maxX - cut, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY + cut),
        ])
    }
}

/// Von Hand gezeichnetes Rechteck mit leicht krummen Linien.
struct WobblyShape: Shape {
    func path(in rect: CGRect) -> Path {
        let wobble = min(rect.width, rect.height) * 0.03 + 1.5
        func point(_ x: CGFloat, _ y: CGFloat, _ seed: Int) -> CGPoint {
            CGPoint(
                x: min(max(x + (noise(seed) - 0.5) * wobble * 2, rect.minX), rect.maxX),
                y: min(max(y + (noise(seed + 50) - 0.5) * wobble * 2, rect.minY), rect.maxY)
            )
        }
        let corners = [
            point(rect.minX + wobble, rect.minY + wobble, 1), point(rect.maxX - wobble, rect.minY + wobble, 2),
            point(rect.maxX - wobble, rect.maxY - wobble, 3), point(rect.minX + wobble, rect.maxY - wobble, 4),
        ]
        var path = Path()
        path.move(to: corners[0])
        for index in 0 ..< 4 {
            let start = corners[index], end = corners[(index + 1) % 4]
            path.addQuadCurve(to: end, control: point((start.x + end.x) / 2, (start.y + end.y) / 2, index + 9))
        }
        path.closeSubpath()
        return path
    }
}

/// Abgerundetes Rechteck, dessen Unterkante wie Schleim herunterläuft.
struct DripShape: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = min(12, rect.width / 4, rect.height / 4)
        let depth = min(12, rect.height * 0.12)
        let count = max(Int(rect.width / 26), 2)
        let step = rect.width / CGFloat(count)
        let base = rect.maxY - depth
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: base))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addQuadCurve(to: CGPoint(x: rect.minX + radius, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + radius), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: base))
        for index in 0 ..< count {
            let start = rect.maxX - CGFloat(index) * step
            let drop = base + depth * (0.35 + 0.65 * noise(index + 3))
            path.addCurve(
                to: CGPoint(x: start - step, y: base),
                control1: CGPoint(x: start - step * 0.2, y: drop + depth * 0.3),
                control2: CGPoint(x: start - step * 0.8, y: drop + depth * 0.3)
            )
        }
        path.closeSubpath()
        return path
    }
}

/// Stern mit vielen Zacken (`depth` nah 1: flache Wellen, klein: spitze Zacken).
struct BurstShape: Shape {
    let points: Int
    let depth: CGFloat
    var isRound = false

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        func point(_ index: Int, _ scale: CGFloat) -> CGPoint {
            let angle = CGFloat(index) / CGFloat(points * 2) * .pi * 2 - .pi / 2
            return CGPoint(x: center.x + cos(angle) * outer * scale, y: center.y + sin(angle) * outer * scale)
        }
        if !isRound {
            return Path(closed: (0 ..< points * 2).map { point($0, $0.isMultiple(of: 2) ? 1 : depth) })
        }
        var path = Path()
        path.move(to: point(-1, depth))
        for index in 0 ..< points {
            path.addQuadCurve(to: point(index * 2 + 1, depth), control: point(index * 2, 1.12))
        }
        path.closeSubpath()
        return path
    }
}

struct HexagonShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = rect.width / 4
        return Path(closed: [
            CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.minX + side, y: rect.minY),
            CGPoint(x: rect.maxX - side, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY),
            CGPoint(x: rect.maxX - side, y: rect.maxY), CGPoint(x: rect.minX + side, y: rect.maxY),
        ])
    }
}

extension Path {
    init(closed points: [CGPoint]) {
        self.init()
        addLines(points)
        closeSubpath()
    }
}
