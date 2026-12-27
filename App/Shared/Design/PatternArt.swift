import SwiftUI

/// Zeichnungen für die Muster im Hintergrund.
enum PatternArt {
    static func stars(in size: CGSize, layer: Int) -> Path {
        var path = Path()
        for index in 0 ..< 70 / (layer + 1) {
            let seed = index * 3 + layer * 500
            let radius = 0.8 + CGFloat(layer) * 0.8 * (0.5 + noise(seed + 2))
            let center = CGPoint(x: size.width * noise(seed), y: size.height * noise(seed + 1))
            path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        return path
    }

    static func sprinkles(in size: CGSize, layer: Int) -> Path {
        var path = Path()
        for index in 0 ..< 24 {
            let seed = index * 3 + layer * 300
            let start = CGPoint(x: size.width * noise(seed), y: size.height * noise(seed + 1))
            let angle = .pi * 2 * noise(seed + 2)
            path.move(to: start)
            path.addLine(to: CGPoint(x: start.x + cos(angle) * 14, y: start.y + sin(angle) * 14))
        }
        return path
    }

    static func ruledLines(in size: CGSize) -> Path {
        var path = Path()
        for y in stride(from: 60, through: size.height, by: 30) {
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: size.width, y: y))
        }
        return path
    }

    /// Spinnennetze in zwei gegenüberliegenden Ecken.
    static func webs(in size: CGSize) -> Path {
        var path = Path()
        for (corner, start) in [(CGPoint(x: size.width, y: 0), CGFloat.pi / 2), (CGPoint(x: 0, y: size.height), -CGFloat.pi / 2)] {
            let reach = min(size.width, size.height) * 0.75
            func point(_ spoke: Int, _ distance: CGFloat) -> CGPoint {
                let angle = start + CGFloat(spoke) / 5 * .pi / 2
                return CGPoint(x: corner.x + cos(angle) * distance, y: corner.y + sin(angle) * distance)
            }
            for spoke in 0 ... 5 {
                path.move(to: corner)
                path.addLine(to: point(spoke, reach))
            }
            for ring in 1 ... 6 {
                let distance = reach * CGFloat(ring) / 6.5
                path.move(to: point(0, distance))
                for spoke in 1 ... 5 {
                    let angle = start + (CGFloat(spoke) - 0.5) / 5 * .pi / 2
                    let control = CGPoint(x: corner.x + cos(angle) * distance * 0.88, y: corner.y + sin(angle) * distance * 0.88)
                    path.addQuadCurve(to: point(spoke, distance), control: control)
                }
            }
        }
        return path
    }

    static func circuit(in size: CGSize) -> Path {
        circuitTraces(in: size).reduce(into: Path()) { path, trace in
            path.addPath(trace)
            guard let start = trace.cgPath.points.first else { return }
            path.addEllipse(in: CGRect(x: start.x - 3, y: start.y - 3, width: 6, height: 6))
        }
    }

    /// Die einzelnen Leiterbahnen. An ihnen laufen im animierten Hintergrund Lichtpunkte entlang.
    static func circuitTraces(in size: CGSize) -> [Path] {
        (0 ..< 26).map { index in
            let seed = index * 4
            var position = CGPoint(x: size.width * noise(seed), y: size.height * noise(seed + 1))
            var path = Path()
            path.move(to: position)
            let direction: CGFloat = index.isMultiple(of: 2) ? 1 : -1
            position.x += direction * (30 + 50 * noise(seed + 2))
            path.addLine(to: position)
            position = CGPoint(x: position.x + direction * 18, y: position.y + 18)
            path.addLine(to: position)
            position.x += direction * (30 + 60 * noise(seed + 3))
            path.addLine(to: position)
            return path
        }
    }

    static func petal(length: CGFloat) -> Path {
        var petal = Path()
        petal.move(to: CGPoint(x: 0, y: -length))
        petal.addQuadCurve(to: CGPoint(x: 0, y: length), control: CGPoint(x: length, y: 0))
        petal.addQuadCurve(to: CGPoint(x: 0, y: -length), control: CGPoint(x: -length * 0.7, y: 0))
        return petal
    }

    static func petals(in size: CGSize) -> Path {
        var path = Path()
        for index in 0 ..< 46 {
            let petal = Self.petal(length: 10 + 16 * noise(index * 4))
            let position = CGAffineTransform(
                translationX: size.width * noise(index * 4 + 1), y: size.height * noise(index * 4 + 2)
            )
            path.addPath(petal, transform: position.rotated(by: .pi * 2 * noise(index * 4 + 3)))
        }
        return path
    }

    /// Bewegungslinien, die auf einen Punkt zulaufen.
    static func speedLines(in size: CGSize) -> Path {
        let center = CGPoint(x: size.width * 0.72, y: size.height * 0.2)
        let reach = size.width + size.height
        var path = Path()
        for index in 0 ..< 70 {
            let angle = CGFloat(index) / 70 * .pi * 2 + 0.05 * noise(index)
            let width = 0.006 + 0.022 * noise(index + 100)
            let start = 90 + 150 * noise(index + 200)
            path.addPath(Path(closed: [
                CGPoint(x: center.x + cos(angle) * start, y: center.y + sin(angle) * start),
                CGPoint(x: center.x + cos(angle - width) * reach, y: center.y + sin(angle - width) * reach),
                CGPoint(x: center.x + cos(angle + width) * reach, y: center.y + sin(angle + width) * reach),
            ]))
        }
        return path
    }

    /// Gitter in Fluchtperspektive wie in alten Videospielen.
    static func grid(in size: CGSize) -> Path {
        var path = gridRows(in: size, phase: 0)
        path.addPath(gridColumns(in: size))
        return path
    }

    /// Querlinien. Wächst `phase` von 0 auf 1, rückt jede Linie genau auf den Platz der nächsten.
    static func gridRows(in size: CGSize, phase: CGFloat) -> Path {
        let horizon = size.height * 0.55
        var path = Path()
        for index in 0 ... 14 {
            let y = horizon + (size.height - horizon) * pow((CGFloat(index) + phase) / 14, 2)
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: size.width, y: y))
        }
        return path
    }

    static func gridColumns(in size: CGSize) -> Path {
        let horizon = size.height * 0.55
        var path = Path()
        for index in -14 ... 14 {
            path.move(to: CGPoint(x: size.width / 2 + CGFloat(index) * size.width * 0.05, y: horizon))
            path.addLine(to: CGPoint(x: size.width / 2 + CGFloat(index) * size.width * 0.3, y: size.height))
        }
        return path
    }

    /// Rasterpunkte wie im gedruckten Comic, nach unten hin größer.
    static func dots(in size: CGSize) -> Path {
        let step: CGFloat = 28
        var path = Path()
        for row in 0 ... Int(size.height / (step / 2)) {
            let y = CGFloat(row) * step / 2
            let radius = 1.5 + 5 * y / max(size.height, 1)
            let shift = row.isMultiple(of: 2) ? 0 : step / 2
            for column in 0 ... Int(size.width / step) + 1 {
                let x = CGFloat(column) * step + shift
                path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            }
        }
        return path
    }

    static func stripes(in size: CGSize) -> Path {
        let width: CGFloat = 26
        var path = Path()
        for x in stride(from: -size.height, through: size.width, by: width * 2) {
            path.addPath(Path(closed: [
                CGPoint(x: x, y: size.height),
                CGPoint(x: x + size.height, y: 0),
                CGPoint(x: x + size.height + width, y: 0),
                CGPoint(x: x + width, y: size.height),
            ]))
        }
        return path
    }
}

extension CGPath {
    /// Eckpunkte eines Linienzugs.
    var points: [CGPoint] {
        var points: [CGPoint] = []
        applyWithBlock { element in
            if [.moveToPoint, .addLineToPoint].contains(element.pointee.type) { points.append(element.pointee.points[0]) }
        }
        return points
    }
}
