import Observation
import SwiftUI
import UIKit

/// Merkt, wann das Gerät Strom sparen soll. Dann steht der Hintergrund still.
@MainActor
@Observable
final class PowerMonitor {
    static let shared = PowerMonitor()

    private(set) var isSaving = ProcessInfo.processInfo.isLowPowerModeEnabled

    private init() {
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isSaving = ProcessInfo.processInfo.isLowPowerModeEnabled }
        }
    }
}

/// Bewegter Hintergrund. Alles läuft als Animation des Systems im Grafikchip, die App selbst rechnet dabei nichts.
struct MotionLayer: UIViewRepresentable {
    let theme: AppTheme
    let motion: AppTheme.Motion

    func makeUIView(context _: Context) -> MotionView { MotionView() }

    func updateUIView(_ view: MotionView, context _: Context) {
        view.setup = MotionView.Setup(
            motion: motion, palette: theme.palette, speed: theme.motionSpeed.factor, amount: theme.motionAmount.factor,
            isFaint: theme.pattern == .none
        )
    }
}

final class MotionView: UIView {
    struct Setup: Equatable {
        let motion: AppTheme.Motion
        let palette: AppTheme.Palette
        let speed: Double
        let amount: Double
        /// Bei Stilen ohne Muster bleibt auch die Bewegung zurückhaltend.
        let isFaint: Bool
    }

    var setup: Setup? { didSet { if setup != oldValue { rebuild() } } }
    private var builtSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
    }

    required init?(coder _: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != builtSize { rebuild() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Verdeckte Seiten geben ihre Ebenen frei und bauen sie beim Zurückkommen neu auf.
        rebuild()
    }

    private var size: CGSize { bounds.size }

    private func rebuild() {
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        builtSize = bounds.size
        guard window != nil, size.width > 0, size.height > 0, let setup else { return }
        let palette = setup.palette
        let accent = UIColor(palette.accent.color), highlight = UIColor(palette.highlight.color)
        let ink = UIColor(palette.background.text)

        switch setup.motion {
        case .auto, .off:
            break
        case .stars:
            scatter([Art.star(.white), Art.star(highlight)], count: 34, scale: 0.35 ... 1, opacity: 0.9, seconds: 3 ... 7, move: .twinkle)
            for index in 0 ..< Int((2 * setup.amount).rounded(.up)) { shootingStar(index) }
        case .petals:
            scatter([Art.petal(highlight), Art.petal(accent)], count: 22, scale: 0.45 ... 1, opacity: 0.4, seconds: 11 ... 20, move: .fall, sway: 46, spins: true)
        case .confetti:
            let colors = [accent, highlight, UIColor(RGB(0xFFD23F).color)]
            scatter(colors.map(Art.sprinkle), count: 28, scale: 0.6 ... 1, opacity: 0.5, seconds: 9 ... 17, move: .fall, sway: 18, spins: true)
        case .bubbles:
            scatter([Art.bubble(ink)], count: 18, scale: 0.25 ... 1, opacity: 0.24, seconds: 12 ... 24, move: .rise, sway: 22)
        case .snow:
            scatter([Art.glow(.white)], count: 46, scale: 0.12 ... 0.4, opacity: 0.8, seconds: 9 ... 20, move: .fall, sway: 26)
        case .embers:
            scatter([Art.glow(accent), Art.glow(highlight)], count: 34, scale: 0.12 ... 0.42, opacity: 0.8, seconds: 6 ... 13, move: .rise, sway: 30)
        case .bats:
            scatter([Art.glow(accent)], count: 12, scale: 0.1 ... 0.25, opacity: 0.6, seconds: 9 ... 16, move: .rise, sway: 24)
            scatter([Art.bat(ink)], count: 6, scale: 0.35 ... 0.8, opacity: 0.4, seconds: 10 ... 18, move: .fly, flaps: true)
        case .doodles:
            scatter(Art.doodles([accent, UIColor(RGB(0xE5383B).color), ink]), count: 14, scale: 0.5 ... 1, opacity: 0.38, seconds: 6 ... 11, move: .twinkle, wobbles: true)
        case .data:
            dataStream(accent, highlight)
        case .grid:
            neonGrid(accent)
        case .clouds:
            clouds([accent, highlight, UIColor(palette.surface.color), accent], opacity: setup.isFaint ? 0.24 : 0.5)
        case .stripes:
            stripes(ink)
        case .speedLines:
            speedLines(ink)
        case .spotlight:
            spotlights(accent)
            scatter([Art.glow(accent)], count: 20, scale: 0.08 ... 0.2, opacity: 0.55, seconds: 7 ... 13, move: .twinkle)
        }
    }

    // MARK: - Viele kleine Teile

    private enum Move { case fall, rise, fly, twinkle }

    private func scatter(
        _ images: [UIImage], count: Int, scale: ClosedRange<CGFloat>, opacity: Float, seconds: ClosedRange<Double>, move: Move,
        sway: CGFloat = 0, spins: Bool = false, flaps: Bool = false, wobbles: Bool = false
    ) {
        guard let setup, !images.isEmpty else { return }
        // Ein iPad bekommt mehr Teile als ein iPhone, aber nie so viele, dass es ruckelt.
        let area = min(max(size.width * size.height / (390 * 844), 0.4), 2.6)
        let total = min(Int(Double(count) * setup.amount * area), 110)
        for index in 0 ..< total {
            func random(_ slot: Int) -> CGFloat { noise(index * 11 + slot + 40) }
            func between(_ range: ClosedRange<CGFloat>, _ slot: Int) -> CGFloat {
                range.lowerBound + (range.upperBound - range.lowerBound) * random(slot)
            }
            let image = images[index % images.count]
            let factor = between(scale, 1)
            let part = CALayer()
            part.contents = image.cgImage
            part.contentsScale = image.scale
            part.bounds = CGRect(x: 0, y: 0, width: image.size.width * factor, height: image.size.height * factor)
            part.position = CGPoint(x: size.width * random(2), y: size.height * random(3))
            part.opacity = opacity * Float(0.5 + 0.5 * random(4))
            layer.addSublayer(part)

            let length = (seconds.lowerBound + (seconds.upperBound - seconds.lowerBound) * Double(random(5))) / setup.speed
            let phase = Double(random(6))
            let margin = part.bounds.height + 20
            switch move {
            case .fall: part.loop("position.y", from: -margin, to: size.height + margin, length, phase: phase)
            case .rise: part.loop("position.y", from: size.height + margin, to: -margin, length, phase: phase)
            case .fly:
                let isRight = index.isMultiple(of: 2)
                let edge = part.bounds.width + 20
                part.loop("position.x", from: isRight ? -edge : size.width + edge, to: isRight ? size.width + edge : -edge, length, phase: phase)
                part.swing("position.y", by: 30, length / 4, phase: phase)
            case .twinkle:
                let blink = CAKeyframeAnimation(keyPath: "opacity")
                blink.values = [0, part.opacity, part.opacity * 0.65, part.opacity, 0]
                part.play(blink, length, phase: phase)
            }
            if sway > 0 { part.swing("position.x", by: sway * (0.5 + random(7)), length / 3, phase: Double(random(8))) }
            if spins { part.loop("transform.rotation.z", from: 0, to: .pi * (index.isMultiple(of: 2) ? 2 : -2), length * 0.6, phase: phase) }
            if wobbles { part.swing("transform.rotation.z", by: 0.25, length / 5, phase: phase) }
            if flaps { part.swing("transform.scale.y", by: 0.4, 0.22, phase: phase, around: 0.65) }
        }
    }

    private func shootingStar(_ index: Int) {
        guard let setup else { return }
        let trail = CAGradientLayer()
        trail.colors = [UIColor.white.withAlphaComponent(0).cgColor, UIColor.white.cgColor]
        trail.startPoint = CGPoint(x: 0, y: 0.5)
        trail.endPoint = CGPoint(x: 1, y: 0.5)
        trail.bounds = CGRect(x: 0, y: 0, width: 130, height: 2)
        trail.cornerRadius = 1
        let angle = CGFloat.pi * 0.2
        trail.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
        trail.opacity = 0
        layer.addSublayer(trail)
        let start = CGPoint(x: size.width * noise(index * 5 + 900) * 0.6, y: size.height * noise(index * 5 + 901) * 0.45)
        let reach = max(size.width, 500) * 0.8
        // Fliegt kurz und wartet dann, bis sie wieder an der Reihe ist.
        let fly = CAKeyframeAnimation(keyPath: "position")
        let end = CGPoint(x: start.x + cos(angle) * reach, y: start.y + sin(angle) * reach)
        fly.values = [start, end, end].map { NSValue(cgPoint: $0) }
        fly.keyTimes = [0, 0.1, 1]
        let shine = CAKeyframeAnimation(keyPath: "opacity")
        shine.values = [0, 0.9, 0, 0]
        shine.keyTimes = [0, 0.04, 0.1, 1]
        let length = (9 + 6 * Double(noise(index + 910))) / setup.speed, phase = Double(noise(index + 920))
        trail.play(fly, length, phase: phase)
        trail.play(shine, length, phase: phase)
    }

    // MARK: - Große Formen

    /// Lichtpunkte, die an den Leiterbahnen entlanglaufen.
    private func dataStream(_ first: UIColor, _ second: UIColor) {
        guard let setup else { return }
        let traces = PatternArt.circuitTraces(in: size)
        let count = min(Int(16 * setup.amount), traces.count * 2)
        let images = [Art.glow(first), Art.glow(second)]
        for index in 0 ..< count {
            let point = CALayer()
            let image = images[index % 2]
            point.contents = image.cgImage
            point.bounds = CGRect(x: 0, y: 0, width: 18, height: 18)
            point.opacity = 0
            layer.addSublayer(point)
            let length = (2.6 + 3 * Double(noise(index + 50))) / setup.speed, phase = Double(noise(index + 80))
            let run = CAKeyframeAnimation(keyPath: "position")
            run.path = traces[index * 7 % traces.count].cgPath
            run.calculationMode = .paced
            let shine = CAKeyframeAnimation(keyPath: "opacity")
            shine.values = [0, 1, 1, 0]
            shine.keyTimes = [0, 0.15, 0.8, 1]
            point.play(run, length, phase: phase)
            point.play(shine, length, phase: phase)
        }
    }

    private func neonGrid(_ color: UIColor) {
        guard let setup else { return }
        let columns = CAShapeLayer(), rows = CAShapeLayer()
        for line in [columns, rows] {
            line.strokeColor = color.withAlphaComponent(0.4).cgColor
            line.fillColor = nil
            line.lineWidth = 1.2
            layer.addSublayer(line)
        }
        columns.path = PatternArt.gridColumns(in: size).cgPath
        rows.path = PatternArt.gridRows(in: size, phase: 0).cgPath
        let drive = CABasicAnimation(keyPath: "path")
        drive.fromValue = PatternArt.gridRows(in: size, phase: 0).cgPath
        drive.toValue = PatternArt.gridRows(in: size, phase: 1).cgPath
        rows.play(drive, 1.4 / setup.speed, phase: 0)
        scatter([Art.star(.white)], count: 18, scale: 0.3 ... 0.7, opacity: 0.5, seconds: 3 ... 7, move: .twinkle)
        layer.sublayers?.dropFirst(2).forEach { star in
            // Sterne nur über dem Horizont.
            star.position.y *= 0.5
        }
    }

    private func clouds(_ colors: [UIColor], opacity: Float) {
        guard let setup else { return }
        let side = max(size.width, size.height) * 0.95
        for (index, color) in colors.prefix(setup.amount < 1 ? 2 : setup.amount > 1 ? 4 : 3).enumerated() {
            let cloud = CAGradientLayer()
            cloud.type = .radial
            cloud.colors = [color.cgColor, color.withAlphaComponent(0).cgColor]
            cloud.startPoint = CGPoint(x: 0.5, y: 0.5)
            cloud.endPoint = CGPoint(x: 1, y: 1)
            cloud.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            cloud.opacity = opacity
            layer.addSublayer(cloud)
            func stop(_ step: Int) -> CGPoint {
                CGPoint(x: size.width * noise(index * 9 + step * 2 + 300), y: size.height * noise(index * 9 + step * 2 + 301))
            }
            cloud.position = stop(0)
            let drift = CAKeyframeAnimation(keyPath: "position")
            drift.values = [stop(0), stop(1), stop(2), stop(0)].map { NSValue(cgPoint: $0) }
            drift.calculationMode = .cubic
            cloud.play(drift, (26 + 8 * Double(index)) / setup.speed, phase: Double(noise(index + 330)))
            cloud.swing("transform.scale", by: 0.18, 7 / setup.speed, phase: Double(noise(index + 340)), around: 1)
        }
    }

    private func stripes(_ color: UIColor) {
        guard let setup else { return }
        // Breiter als der Bildschirm und um genau einen Streifen verschoben, so sieht man keinen Übergang.
        let period: CGFloat = 52
        let wide = CGSize(width: size.width + period * 2, height: size.height)
        let shape = CAShapeLayer()
        shape.frame = CGRect(origin: CGPoint(x: -period, y: 0), size: wide)
        shape.path = PatternArt.stripes(in: wide).cgPath
        shape.fillColor = color.withAlphaComponent(0.09).cgColor
        layer.addSublayer(shape)
        shape.loop("transform.translation.x", from: 0, to: period, 5 / setup.speed, phase: 0)
    }

    /// Striche, die wie im Manga aus der Mitte herausschießen.
    private func speedLines(_ color: UIColor) {
        guard let setup else { return }
        let center = CGPoint(x: size.width * 0.72, y: size.height * 0.2)
        let reach = size.width + size.height
        for index in 0 ..< Int(18 * setup.amount) {
            let angle = CGFloat.pi * 2 * noise(index * 3 + 500)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: center.x + cos(angle) * 90, y: center.y + sin(angle) * 90))
            path.addLine(to: CGPoint(x: center.x + cos(angle) * reach, y: center.y + sin(angle) * reach))
            let line = CAShapeLayer()
            line.path = path
            line.strokeColor = color.withAlphaComponent(0.2).cgColor
            line.lineWidth = 1.5 + 3 * noise(index * 3 + 501)
            line.lineCap = .round
            line.strokeEnd = 0
            layer.addSublayer(line)
            let length = (1.6 + 2.2 * Double(noise(index * 3 + 502))) / setup.speed, phase = Double(noise(index + 560))
            let head = CAKeyframeAnimation(keyPath: "strokeEnd"), tail = CAKeyframeAnimation(keyPath: "strokeStart")
            head.values = [0, 1, 1]
            head.keyTimes = [0, 0.45, 1]
            tail.values = [0, 0, 1, 1]
            tail.keyTimes = [0, 0.12, 0.55, 1]
            line.play(head, length, phase: phase)
            line.play(tail, length, phase: phase)
        }
    }

    private func spotlights(_ color: UIColor) {
        guard let setup else { return }
        let reach = size.height * 1.25
        for index in 0 ..< (setup.amount > 1 ? 3 : 2) {
            let beam = CAGradientLayer()
            beam.colors = [color.withAlphaComponent(0.26).cgColor, color.withAlphaComponent(0).cgColor]
            beam.bounds = CGRect(x: 0, y: 0, width: size.width * 0.75, height: reach)
            // Dreht sich um die Lampe oben.
            beam.anchorPoint = CGPoint(x: 0.5, y: 0)
            beam.position = CGPoint(x: size.width * (0.2 + 0.6 * CGFloat(index) / (setup.amount > 1 ? 2 : 1)), y: -40)
            let cone = CGMutablePath()
            cone.addLines(between: [
                CGPoint(x: beam.bounds.midX - 14, y: 0), CGPoint(x: beam.bounds.midX + 14, y: 0),
                CGPoint(x: beam.bounds.maxX, y: reach), CGPoint(x: 0, y: reach),
            ])
            cone.closeSubpath()
            let mask = CAShapeLayer()
            mask.path = cone
            beam.mask = mask
            layer.addSublayer(beam)
            beam.swing("transform.rotation.z", by: 0.32, (7 + 2 * Double(index)) / setup.speed, phase: Double(index) * 0.45)
        }
    }
}

// MARK: - Animationen

private extension CALayer {
    /// Spielt endlos ab. `phase` verschiebt den Anfang, damit nicht alles im Gleichschritt läuft.
    func play(_ animation: CAAnimation, _ seconds: Double, phase: Double) {
        animation.duration = max(seconds, 0.05)
        animation.repeatCount = .infinity
        // Ohne Phase beginnt die Bewegung in der Mitte ihres Laufs, sonst wäre der Hintergrund anfangs leer.
        animation.timeOffset = animation.duration * phase
        animation.isRemovedOnCompletion = false
        add(animation, forKey: nil)
    }

    func loop(_ key: String, from: CGFloat, to: CGFloat, _ seconds: Double, phase: Double) {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        play(animation, seconds, phase: phase)
    }

    /// Pendelt um den eigenen Platz oder, mit `around`, um einen festen Wert.
    func swing(_ key: String, by amount: CGFloat, _ seconds: Double, phase: Double, around middle: CGFloat? = nil) {
        let animation = CAKeyframeAnimation(keyPath: key)
        let base = middle ?? 0
        animation.values = [base, base + amount, base, base - amount, base]
        animation.timingFunctions = [CAMediaTimingFunctionName.easeOut, .easeIn, .easeOut, .easeIn].map { CAMediaTimingFunction(name: $0) }
        animation.isAdditive = middle == nil
        play(animation, seconds * 2, phase: phase)
    }
}

// MARK: - Bilder der Teile

@MainActor
private enum Art {
    private static func draw(_ width: CGFloat, _ height: CGFloat, _ content: (CGContext) -> Void) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { content($0.cgContext) }
    }

    static func glow(_ color: UIColor) -> UIImage {
        draw(40, 40) { context in
            let colors = [UIColor.white.cgColor, color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.35, 1]) else { return }
            let center = CGPoint(x: 20, y: 20)
            context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: 20, options: [])
        }
    }

    static func star(_ color: UIColor) -> UIImage {
        draw(26, 26) { context in
            context.addPath(BurstShape(points: 4, depth: 0.22).path(in: CGRect(x: 1, y: 1, width: 24, height: 24)).cgPath)
            context.setFillColor(color.cgColor)
            context.fillPath()
        }
    }

    static func petal(_ color: UIColor) -> UIImage {
        draw(34, 56) { context in
            context.translateBy(x: 14, y: 28)
            context.addPath(PatternArt.petal(length: 26).cgPath)
            context.setFillColor(color.cgColor)
            context.fillPath()
        }
    }

    static func sprinkle(_ color: UIColor) -> UIImage {
        draw(8, 24) { context in
            context.addPath(CGPath(roundedRect: CGRect(x: 1, y: 1, width: 6, height: 22), cornerWidth: 3, cornerHeight: 3, transform: nil))
            context.setFillColor(color.cgColor)
            context.fillPath()
        }
    }

    static func bubble(_ color: UIColor) -> UIImage {
        draw(84, 84) { context in
            context.setFillColor(color.withAlphaComponent(0.25).cgColor)
            context.fillEllipse(in: CGRect(x: 4, y: 4, width: 76, height: 76))
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(4)
            context.strokeEllipse(in: CGRect(x: 4, y: 4, width: 76, height: 76))
            context.setLineCap(.round)
            context.setLineWidth(6)
            context.addArc(center: CGPoint(x: 42, y: 42), radius: 26, startAngle: .pi * 1.05, endAngle: .pi * 1.4, clockwise: false)
            context.strokePath()
        }
    }

    static func bat(_ color: UIColor) -> UIImage {
        draw(100, 48) { context in
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 50, y: 14))
            path.addLine(to: CGPoint(x: 55, y: 6))
            path.addLine(to: CGPoint(x: 58, y: 16))
            path.addQuadCurve(to: CGPoint(x: 98, y: 8), control: CGPoint(x: 76, y: 2))
            path.addQuadCurve(to: CGPoint(x: 82, y: 32), control: CGPoint(x: 84, y: 16))
            path.addQuadCurve(to: CGPoint(x: 66, y: 34), control: CGPoint(x: 74, y: 24))
            path.addQuadCurve(to: CGPoint(x: 50, y: 46), control: CGPoint(x: 56, y: 32))
            path.addQuadCurve(to: CGPoint(x: 34, y: 34), control: CGPoint(x: 44, y: 32))
            path.addQuadCurve(to: CGPoint(x: 18, y: 32), control: CGPoint(x: 26, y: 24))
            path.addQuadCurve(to: CGPoint(x: 2, y: 8), control: CGPoint(x: 16, y: 16))
            path.addQuadCurve(to: CGPoint(x: 42, y: 16), control: CGPoint(x: 24, y: 2))
            path.addLine(to: CGPoint(x: 45, y: 6))
            path.closeSubpath()
            context.addPath(path)
            context.setFillColor(color.cgColor)
            context.fillPath()
        }
    }

    /// Stern, Herz, Spirale und Zickzack wie mit dem Stift gezeichnet.
    static func doodles(_ colors: [UIColor]) -> [UIImage] {
        let star = BurstShape(points: 5, depth: 0.45).path(in: CGRect(x: 6, y: 6, width: 44, height: 44)).cgPath
        let heart = CGMutablePath()
        heart.move(to: CGPoint(x: 28, y: 48))
        heart.addCurve(to: CGPoint(x: 28, y: 18), control1: CGPoint(x: -6, y: 26), control2: CGPoint(x: 14, y: 0))
        heart.addCurve(to: CGPoint(x: 28, y: 48), control1: CGPoint(x: 42, y: 0), control2: CGPoint(x: 62, y: 26))
        let spiral = CGMutablePath()
        for step in 0 ... 60 {
            let angle = CGFloat(step) / 60 * .pi * 5, radius = 2 + CGFloat(step) / 60 * 20
            let point = CGPoint(x: 28 + cos(angle) * radius, y: 28 + sin(angle) * radius)
            if step == 0 { spiral.move(to: point) } else { spiral.addLine(to: point) }
        }
        let zigzag = CGMutablePath()
        zigzag.addLines(between: (0 ... 6).map { CGPoint(x: 4 + CGFloat($0) * 8, y: $0.isMultiple(of: 2) ? 20 : 36) })
        return [star, heart, spiral, zigzag].enumerated().map { index, path in
            draw(56, 56) { context in
                context.addPath(path)
                context.setStrokeColor(colors[index % colors.count].cgColor)
                context.setLineWidth(2.6)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.strokePath()
            }
        }
    }
}
