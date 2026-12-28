import SwiftUI

/// Haltung der Figur in einem Augenblick. Längen in Punkten der Zeichnung (1024 × 1024), Winkel in Grad.
struct MascotPose {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var angle: CGFloat = 0
    var scaleX: CGFloat = 1
    var scaleY: CGFloat = 1
    var leaf: CGFloat = 0
    var sway: CGFloat = 0
    var lookX: CGFloat = 0
    var lookY: CGFloat = 0
    /// 0: offen, 1: zu.
    var blink: CGFloat = 0
    /// Der Schnabel geht beim Reden auf und zu.
    var talk: CGFloat = 0
    var isAsleep = false
    /// Wechselt ein paar Mal in der Sekunde, damit Bleistiftstriche leben.
    var boil = 0
}

/// Liest die Kurzschreibweise von SVG, so weit die Figur sie braucht: M, L, C, Q, h, v und Z.
enum SVG {
    @MainActor private static var known: [String: Path] = [:]

    @MainActor
    static func path(_ data: String) -> Path {
        if let path = known[data] { return path }
        let path = parse(data)
        known[data] = path
        return path
    }

    private static func parse(_ data: String) -> Path {
        var path = Path()
        var command: Character = "M"
        var numbers: [CGFloat] = []
        var text = ""

        func point(_ index: Int) -> CGPoint { CGPoint(x: numbers[index], y: numbers[index + 1]) }
        func draw() {
            let current = path.currentPoint ?? .zero
            switch command {
            case "M" where numbers.count == 2:
                path.move(to: point(0))
                command = "L"
            case "L" where numbers.count == 2: path.addLine(to: point(0))
            case "Q" where numbers.count == 4: path.addQuadCurve(to: point(2), control: point(0))
            case "C" where numbers.count == 6: path.addCurve(to: point(4), control1: point(0), control2: point(2))
            case "h" where numbers.count == 1: path.addLine(to: CGPoint(x: current.x + numbers[0], y: current.y))
            case "v" where numbers.count == 1: path.addLine(to: CGPoint(x: current.x, y: current.y + numbers[0]))
            default: return
            }
            numbers = []
        }
        func finishNumber() {
            guard !text.isEmpty else { return }
            if let number = Double(text) { numbers.append(CGFloat(number)) }
            text = ""
            draw()
        }
        for letter in data {
            if letter.isNumber || letter == "." {
                text.append(letter)
            } else if letter == "-" {
                finishNumber()
                text = "-"
            } else {
                finishNumber()
                if letter == "Z" {
                    path.closeSubpath()
                } else if letter.isLetter {
                    command = letter
                    numbers = []
                }
            }
        }
        finishNumber()
        return path
    }
}

/// Zeichnet Pluuu aus einzelnen Teilen, damit sich Augen, Blatt und Kleidung bewegen können. Die Formen sind dieselben wie im
/// App-Symbol (Scripts/appletv-icon.py), die Kostüme wie in Art.xcassets. Die Windows-App zeichnet dasselbe in `MascotArt.cs`.
@MainActor
struct MascotArt {
    static let side: CGFloat = 1024
    private static let ink = RGB(0x1A0B2E).color
    /// Unterkante des Körpers. Dort steht die Figur, um diesen Punkt kippt und staucht sie sich.
    private static let foot = CGPoint(x: 512, y: 903)

    private static let body = "M512 250 C 590 228 690 238 762 300 C 832 360 870 450 870 545 C 870 750 720 903 512 903 C 304 903 154 750 154 545 C 154 450 192 360 262 300 C 334 238 434 228 512 250 Z"
    private static let bodyShade = "M190 684 C 300 800 420 814 512 814 C 690 812 812 720 838 560 C 850 760 700 886 512 886 C 340 886 230 800 190 684 Z"
    private static let bodyLight = "M452 270 C 300 258 186 390 186 530 C 186 580 204 606 236 601 C 240 430 300 310 452 270 Z"
    private static let leaf = "M556 187 C 622 86 730 88 800 138 C 752 244 640 240 556 187 Z"
    private static let stem = "M513 250 C 508 190 526 146 566 112"
    private static let beak = "M448 620 C 448 602 458 598 474 607 L 626 696 C 644 707 644 724 626 734 L 474 822 C 458 831 448 828 448 810 Z"
    private static let heart = "M0 38 C -62 -4 -44 -46 -18 -40 C -6 -38 0 -26 0 -22 C 0 -26 6 -38 18 -40 C 44 -46 62 -4 0 38 Z"
    private static let gold = RGB(0xFFC928).color

    private static let star: Path = {
        var path = Path()
        for index in 0 ..< 10 {
            let angle = Double(index) * .pi / 5 - .pi / 2, radius: Double = index % 2 == 0 ? 42 : 18
            let point = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }()

    let outfit: Outfit
    let pose: MascotPose
    /// Bleistiftstriche zittern, alles andere ist glatt.
    private var wobbles = false

    init(outfit: Outfit, pose: MascotPose) {
        self.outfit = outfit
        self.pose = pose
    }

    // MARK: - Werkzeuge

    private func shaky(_ path: Path) -> Path {
        guard wobbles else { return path }
        var step = 0
        func moved(_ point: CGPoint) -> CGPoint {
            step += 1
            func noise(_ slot: Int) -> CGFloat {
                let value = sin(Double(step * 37 + slot * 71 + pose.boil * 113)) * 43758.5453
                return CGFloat(value - value.rounded(.down) - 0.5) * 15
            }
            return CGPoint(x: point.x + noise(1), y: point.y + noise(2))
        }
        var result = Path()
        path.forEach { element in
            switch element {
            case .move(let point): result.move(to: point)
            case .line(let point): result.addLine(to: moved(point))
            case .quadCurve(let point, let control): result.addQuadCurve(to: point, control: moved(control))
            case .curve(let point, let one, let two): result.addCurve(to: point, control1: moved(one), control2: moved(two))
            case .closeSubpath: result.closeSubpath()
            }
        }
        return result
    }

    private func fill(_ context: GraphicsContext, _ path: Path, _ color: Color) {
        context.fill(shaky(path), with: .color(color))
    }

    private func line(_ context: GraphicsContext, _ path: Path, _ color: Color, _ width: CGFloat) {
        context.stroke(shaky(path), with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    /// Gefüllte Form mit Kontur.
    private func shape(_ context: GraphicsContext, _ path: Path, _ color: Color, _ width: CGFloat = 24) {
        fill(context, path, color)
        line(context, path, Self.ink, width)
    }

    private func fill(_ context: GraphicsContext, _ data: String, _ color: Color) { fill(context, SVG.path(data), color) }
    private func line(_ context: GraphicsContext, _ data: String, _ color: Color, _ width: CGFloat) { line(context, SVG.path(data), color, width) }
    private func shape(_ context: GraphicsContext, _ data: String, _ color: Color, _ width: CGFloat = 24) { shape(context, SVG.path(data), color, width) }

    private func oval(_ context: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: Color, line: CGFloat = 0) {
        let path = Path(ellipseIn: CGRect(x: x - width, y: y - height, width: width * 2, height: height * 2))
        if line > 0 { shape(context, path, color, line) } else { fill(context, path, color) }
    }

    private func box(_ context: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ right: CGFloat, _ bottom: CGFloat, _ radius: CGFloat, _ color: Color, line: CGFloat = 0) {
        let path = Path(roundedRect: CGRect(x: x, y: y, width: right - x, height: bottom - y), cornerRadius: radius)
        if line > 0 { shape(context, path, color, line) } else { fill(context, path, color) }
    }

    /// Verschoben, gedreht und vergrößert zeichnen. Der äußere Zustand bleibt, wie er war.
    private func turned(_ context: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ angle: CGFloat, scale: CGFloat = 1, _ draw: (GraphicsContext) -> Void) {
        var inner = context
        inner.translateBy(x: x, y: y)
        inner.rotate(by: .degrees(angle))
        if scale != 1 { inner.scaleBy(x: scale, y: scale) }
        draw(inner)
    }

    private func rotated(_ context: GraphicsContext, _ angle: CGFloat, _ x: CGFloat, _ y: CGFloat, _ draw: (GraphicsContext) -> Void) {
        turned(context, x, y, angle) { inner in
            var inner = inner
            inner.translateBy(x: -x, y: -y)
            draw(inner)
        }
    }

    // MARK: - Figur

    /// Zeichnet in ein Quadrat von `side` Punkten. Beim Hüpfen ragt die Figur darüber hinaus.
    func draw(in outer: GraphicsContext) {
        var context = outer
        let room = outfit.headroom
        if room > 0 {
            let scale = Self.side / (Self.side + room)
            context.translateBy(x: (Self.side - Self.side * scale) / 2, y: room * scale)
            context.scaleBy(x: scale, y: scale)
        }
        // Je höher die Figur springt, desto kleiner und heller wird ihr Schatten.
        let height = min(max(-pose.y / 320, 0), 1)
        oval(context, 512 + pose.x, 930, 250 * (1 - height * 0.45), 26 * (1 - height * 0.4), .black.opacity(0.22 * (1 - height * 0.6)))

        context.translateBy(x: pose.x + Self.foot.x, y: pose.y + Self.foot.y)
        context.rotate(by: .degrees(pose.angle))
        context.scaleBy(x: pose.scaleX, y: pose.scaleY)
        context.translateBy(x: -Self.foot.x, y: -Self.foot.y)

        var pencil = self
        pencil.wobbles = outfit.skin == .sketch
        if outfit.extra == .wings { pencil.drawWings(context) }
        pencil.drawLeaf(context)
        pencil.drawBody(context)
        if outfit.extra == .scarf { pencil.drawScarf(context) }
        pencil.drawFace(context)
        drawGlasses(context)
        drawHead(context)
        pencil.drawExtra(context)
    }

    private func drawLeaf(_ context: GraphicsContext) {
        rotated(context, pose.leaf, 556, 187) {
            shape($0, Self.leaf, outfit.leaf.color, 30)
            line($0, "M566 188 L762 146", Self.ink, 14)
        }
        rotated(context, pose.leaf * 0.3, 513, 250) {
            line($0, Self.stem, Self.ink, 58)
            line($0, Self.stem, RGB(outfit.skin == .ink ? 0x4B4B4B : 0x8A5A2B).color, 26)
        }
    }

    private func drawBody(_ context: GraphicsContext) {
        fill(context, Self.body, outfit.body.color)
        var smooth = self
        smooth.wobbles = false
        smooth.drawSkin(context)
        if outfit.skin == .sketch {
            for data in ["M180 670 L265 780", "M225 655 L330 785", "M275 650 L375 775", "M715 770 L800 670", "M665 790 L775 690"] { line(context, data, Self.ink, 9) }
        }
        line(context, Self.body, Self.ink, 30)
        if outfit.skin == .ink {
            shape(context, "M858 230 C 888 280 892 300 892 318 C 892 361 826 361 826 318 C 826 300 834 270 858 230 Z", .white, 16)
        }
    }

    /// Alles, was auf dem Körper liegt und nicht über seinen Rand ragt.
    private func drawSkin(_ outer: GraphicsContext) {
        var context = outer
        context.clip(to: SVG.path(Self.body))
        let light = outfit.light.color
        if outfit.skin != .shine { fill(context, Self.bodyShade, outfit.dark.color) }
        switch outfit.skin {
        case .sprinkles:
            let sprinkles: [(CGFloat, CGFloat, CGFloat, UInt32)] = [
                (350, 300, 40, 0xFFF27A), (470, 310, 75, 0x5CE1E6), (610, 290, 110, 0xFFFFFF), (720, 330, 30, 0xFFF27A), (240, 420, 100, 0x5CE1E6),
                (800, 450, 80, 0x5CE1E6), (215, 700, 130, 0xFFF27A), (300, 790, 20, 0xFFFFFF), (400, 850, 70, 0x5CE1E6), (560, 860, 10, 0xFFF27A),
                (690, 800, 50, 0xFFFFFF), (800, 690, 120, 0xFFF27A), (210, 560, 60, 0xFFFFFF), (690, 620, 15, 0x5CE1E6),
            ]
            for (x, y, angle, color) in sprinkles { turned(context, x, y, angle) { line($0, "M-20 0 L20 0", RGB(color).color, 22) } }
        case .dots:
            for row in 0 ..< 7 {
                for column in 0 ..< 7 { oval(context, CGFloat(170 + column * 120 + row % 2 * 60), CGFloat(290 + row * 100), 24, 24, light.opacity(0.6)) }
            }
        case .stripes:
            for x in stride(from: -500, to: 1100, by: 150) { line(context, "M\(x) 940 L\(x + 720) 220", light.opacity(0.43), 52) }
        case .shine:
            let gradient = Gradient(stops: [
                .init(color: light.opacity(0.5), location: 0), .init(color: outfit.body.color.opacity(0), location: 0.4), .init(color: outfit.dark.color, location: 1),
            ])
            context.fill(SVG.path(Self.body), with: .linearGradient(gradient, startPoint: CGPoint(x: 250, y: 250), endPoint: CGPoint(x: 760, y: 900)))
            line(context, "M735 345 C 795 400 815 450 818 515", .white.opacity(0.85), 22)
        case .plain, .ink, .sketch:
            break
        }
        if outfit.skin != .sketch { fill(context, Self.bodyLight, light) }
    }

    private func drawFace(_ context: GraphicsContext) {
        oval(context, 270, 622, 50, 30, outfit.cheek.color)
        oval(context, 754, 622, 50, 30, outfit.cheek.color)
        if outfit.skin == .ink {
            for data in ["M250 592 L292 652", "M212 602 L250 658", "M770 592 L732 652", "M808 602 L770 658"] { line(context, data, Self.ink, 16) }
        }
        drawEye(context, 372, side: 1)
        drawEye(context, 652, side: -1)
        if outfit.extra == .wings {
            shape(context, "M462 812 L512 800 L494 868 Z", .white, 14)
            shape(context, "M556 780 L604 758 L592 822 Z", .white, 14)
        }
        var mouth = context
        mouth.translateBy(x: 530, y: 714)
        mouth.scaleBy(x: 1 + pose.talk * 0.08, y: 1 + pose.talk * 0.2)
        mouth.translateBy(x: -530, y: -714)
        shape(mouth, Self.beak, outfit.beak.color, 28)
        box(mouth, 468, 644, 484, 724, 8, .white.opacity(0.6))
    }

    /// `side` 1: linkes Auge, -1: rechtes. Die Pupillen schauen leicht zur Mitte.
    private func drawEye(_ context: GraphicsContext, _ x: CGFloat, side: CGFloat) {
        let y: CGFloat = 470
        func arc(_ width: CGFloat, _ start: CGFloat, _ bend: CGFloat, _ thickness: CGFloat) {
            var path = Path()
            path.move(to: CGPoint(x: x - width, y: y + start))
            path.addQuadCurve(to: CGPoint(x: x + width, y: y + start), control: CGPoint(x: x, y: y + start + bend))
            line(context, path, Self.ink, thickness)
        }
        // Schlafend hängt der Bogen nach unten, fröhlich zeigt er nach oben.
        if pose.isAsleep { return arc(78, 14, 98, 30) }
        if outfit.eyes == .happy { return arc(78, 14, -119, 30) }
        let open = 1 - min(max(pose.blink, 0), 1)
        if open < 0.12 { return arc(88, 6, 28, 28) }

        var eye = context
        eye.translateBy(x: x, y: y)
        eye.scaleBy(x: 1, y: open)
        eye.translateBy(x: -x, y: -y)
        oval(eye, x, y, 96, 112, outfit.eyeWhite.color, line: 24)
        var inside = eye
        inside.clip(to: Path(ellipseIn: CGRect(x: x - 84, y: y - 100, width: 168, height: 200)))
        let px = x + side * 22 + pose.lookX * 27, py = y + 16 + pose.lookY * 32
        switch outfit.eyes {
        case .hearts:
            turned(inside, px, py, 0, scale: 1.5) { fill($0, Self.heart, RGB(0xFF3D7F).color) }
        case .cat:
            oval(inside, px, py - 6, 66, 78, RGB(0x9BE15D).color)
            oval(inside, px, py - 6, 17, 64, Self.ink)
            oval(inside, px + 18, py - 34, 15, 15, .white)
        case .stars:
            oval(inside, px, py, 48, 60, Self.ink)
            turned(inside, px + 6, py - 6, 0, scale: 0.92) { fill($0, Self.star, .white) }
        case .normal, .happy, .sleepy:
            oval(inside, px, py, 48, 60, Self.ink)
            oval(inside, px + 18, py - 26, 19, 19, .white)
        }
        if outfit.eyes == .sleepy {
            // Das Lid hat die Farbe des Körpers.
            inside.fill(Path(CGRect(x: x - 100, y: y - 120, width: 200, height: 112)), with: .color(outfit.body.color))
            line(inside, side > 0 ? "M276 462 L468 462" : "M556 462 L748 462", Self.ink, 20)
            line(eye, Path(ellipseIn: CGRect(x: x - 96, y: y - 112, width: 192, height: 224)), Self.ink, 24)
        }
    }

    // MARK: - Kleidung

    private func drawWings(_ context: GraphicsContext) {
        let color = RGB(0x3F2560).color, flap = pose.sway * 14
        rotated(context, flap, 230, 480) {
            shape($0, "M230 380 C 150 420 80 380 44 306 C 20 420 30 520 78 640 C 96 590 118 590 140 620 C 160 580 190 580 230 620 Z", color, 22)
        }
        rotated(context, -flap, 794, 480) {
            shape($0, "M794 380 C 874 420 944 380 980 306 C 1004 420 994 520 946 640 C 928 590 906 590 884 620 C 864 580 834 580 794 620 Z", color, 22)
        }
    }

    private func drawScarf(_ context: GraphicsContext) {
        let red = RGB(0xE5383B).color
        rotated(context, pose.sway * 9, 330, 850) {
            shape($0, "M280 830 L372 850 L352 1000 L252 976 Z", red)
            line($0, "M268 920 L362 942", .white, 22)
        }
        shape(context, "M196 742 C 300 850 420 868 512 868 C 620 866 744 832 828 736 L 850 800 C 770 900 640 944 512 944 C 380 944 260 900 176 806 Z", red)
        for data in ["M300 846 L282 898", "M420 880 L412 930", "M590 878 L600 930", "M730 832 L756 880"] { line(context, data, .white, 22) }
    }

    private static let pixelShape = "M192 398 L836 398 L836 452 L812 452 L812 506 L786 506 L786 560 L760 560 L760 610 L600 610 L600 560 L574 560 L574 506 L548 506 L548 470 L480 470 L480 506 L454 506 L454 560 L428 560 L428 610 L268 610 L268 560 L242 560 L242 506 L216 506 L216 452 L192 452 Z"

    private func drawGlasses(_ context: GraphicsContext) {
        let cyan = RGB(0x2DE2FF).color
        switch outfit.glasses {
        case .none:
            break
        case .cinema:
            shape(context, "M226 384 L822 384 L816 600 L600 600 C 570 600 552 520 516 510 C 480 520 462 600 432 600 L232 600 Z", .white)
            box(context, 262, 420, 440, 560, 6, RGB(0xFF4455).color, line: 18)
            box(context, 590, 420, 784, 560, 6, RGB(0x36B0FF).color, line: 18)
        case .visor:
            shape(context, "M156 398 L868 372 L880 528 L610 548 L556 506 L470 506 L420 556 L172 538 Z", RGB(0xFCEE0A).color)
            shape(context, "M214 440 L822 420 L828 484 L590 500 L560 470 L464 470 L418 510 L222 498 Z", RGB(0x171A2C).color, 12)
            for data in ["M250 470 L456 466 L486 446 L540 446 L570 464 L796 456", "M640 330 L712 262 L786 262", "M196 860 L280 860 L330 806"] { line(context, data, cyan, 14) }
        case .pixel:
            shape(context, Self.pixelShape, RGB(0x0B0714).color, 40)
            line(context, Self.pixelShape, cyan, 14)
            for x in [270, 590] { fill(context, "M\(x) 440 h64 v64 h-32 v-32 h-32 Z", .white) }
        case .hearts:
            line(context, "M470 440 C 500 420 524 420 554 440", Self.ink, 26)
            for x: CGFloat in [366, 658] {
                turned(context, x, 478, 0, scale: 3.1) {
                    fill($0, Self.heart, RGB(0xFF4F9A).color.opacity(0.8))
                    line($0, Self.heart, Self.ink, 9)
                    line($0, "M-26 -22 C -34 -14 -34 -4 -28 6", .white.opacity(0.82), 6)
                }
            }
        case .round:
            line(context, "M492 460 C 504 446 520 446 532 460", Self.ink, 26)
            for x: CGFloat in [372, 652] {
                let ring = Path(ellipseIn: CGRect(x: x - 128, y: 344, width: 256, height: 256))
                fill(context, ring, .white.opacity(0.16))
                line(context, ring, Self.ink, 34)
                line(context, ring, RGB(0xFFC233).color, 14)
            }
        }
    }

    private func drawHead(_ context: GraphicsContext) {
        switch outfit.head {
        case .none:
            break
        case .headband:
            let red = RGB(0xE8202E).color
            rotated(context, pose.sway * 8, 850, 380) {
                shape($0, "M846 372 L962 268 L934 356 Z", red, 20)
                shape($0, "M846 384 L956 384 L900 438 Z", red, 20)
            }
            shape(context, "M190 344 C 300 268 420 262 512 268 C 620 262 750 280 838 356 L 862 420 C 760 352 640 336 512 338 C 390 336 268 352 168 424 Z", red, 22)
            box(context, 430, 268, 590, 352, 10, RGB(0xD5DEE8).color, line: 20)
            line(context, "M510 286 L510 334 M478 310 L542 310", Self.ink, 14)
        case .headphones:
            let blue = RGB(0x4C9BFF).color, band = "M142 470 C 142 70 892 70 892 470"
            line(context, band, Self.ink, 58)
            line(context, band, blue, 28)
            box(context, 88, 430, 198, 640, 46, blue, line: 24)
            box(context, 836, 430, 946, 640, 46, blue, line: 24)
        case .crown:
            turned(context, 400, 262, -14) { hat in
                shape(hat, "M-150 40 L-172 -112 L-84 -44 L0 -150 L84 -44 L172 -112 L150 40 C 60 62 -60 62 -150 40 Z", Self.gold)
                line(hat, "M-134 12 C -50 32 50 32 134 12", RGB(0xE09A12).color, 14)
                oval(hat, 0, -30, 24, 24, RGB(0xFF3D7F).color, line: 12)
                for (x, y, size): (CGFloat, CGFloat, CGFloat) in [(-172, -118, 20), (172, -118, 20), (0, -158, 22)] { oval(hat, x, y, size, size, RGB(0x36D6FF).color, line: 12) }
            }
        case .partyHat:
            turned(context, 400, 272, -14) { hat in
                shape(hat, "M-138 24 L0 -300 L138 24 C 60 52 -60 52 -138 24 Z", RGB(0xFF5FA2).color)
                var stripes = hat
                stripes.clip(to: SVG.path("M-126 20 L0 -276 L126 20 C 60 42 -60 42 -126 20 Z"))
                for data in ["M-160 -20 L80 -140", "M-150 70 L160 -80", "M-70 -140 L60 -220"] { line(stripes, data, RGB(0x5CE1E6).color, 32) }
                rotated(hat, pose.sway * 14, 0, -290) { top in
                    for angle in stride(from: CGFloat(0), to: 360, by: 60) { turned(top, 0, -308, angle) { line($0, "M0 0 L0 -44", Self.gold, 22) } }
                    oval(top, 0, -308, 24, 24, Self.gold)
                }
            }
        case .wizardHat:
            let cloth = RGB(0x3B2A8C).color
            turned(context, 410, 268, -10) { hat in
                turned(hat, 0, 0, pose.sway * 4) { cone in
                    shape(cone, "M-150 10 C -90 -120 -70 -240 40 -330 C 70 -300 96 -290 130 -292 C 90 -250 96 -120 150 10 Z", cloth)
                    for (x, y, angle, scale): (CGFloat, CGFloat, CGFloat, CGFloat) in [(-20, -90, 12, 0.9), (48, -190, -10, 0.6), (78, -60, 30, 0.5)] {
                        turned(cone, x, y, angle, scale: scale) { fill($0, Self.star, Self.gold) }
                    }
                }
                shape(hat, "M-262 30 C -180 -30 180 -30 262 30 C 180 84 -180 84 -262 30 Z", cloth)
                line(hat, "M-150 6 C -60 28 60 28 150 6", Self.gold, 26)
            }
        case .santaHat:
            turned(context, 410, 276, -10) { hat in
                turned(hat, 0, 0, pose.sway * 7) { tip in
                    shape(tip, "M-170 6 C -150 -150 -20 -270 110 -236 C 210 -210 262 -130 268 -40 C 210 -110 176 -120 150 -110 C 170 -60 170 -30 168 6 Z", RGB(0xE5383B).color)
                    oval(tip, 268, -28, 48, 48, .white, line: 22)
                }
                box(hat, -206, -26, 206, 56, 42, .white, line: 24)
            }
        case .cap:
            shape(context, "M214 344 C 236 190 380 170 512 176 C 650 170 786 200 810 344 C 700 300 330 300 214 344 Z", RGB(0x2F80ED).color)
            shape(context, "M226 336 C 130 330 60 370 36 420 C 140 404 270 372 392 316 C 330 316 270 324 226 336 Z", RGB(0x1B5FC1).color)
            line(context, "M512 180 L512 300 M360 196 C 330 230 320 270 318 306 M664 196 C 694 230 704 270 706 306", Self.ink.opacity(0.47), 10)
            oval(context, 512, 176, 24, 16, RGB(0x1B5FC1).color, line: 16)
        case .flower:
            turned(context, 330, 296, pose.sway * 10) { flower in
                for angle in stride(from: CGFloat(0), to: 360, by: 60) { turned(flower, 0, 0, angle) { oval($0, 0, -62, 40, 46, RGB(0xFF8AC4).color, line: 20) } }
                oval(flower, 0, 0, 42, 42, Self.gold, line: 18)
            }
        case .helmet:
            oval(context, 512, 552, 450, 450, .white.opacity(0.09))
            let glass = Path(ellipseIn: CGRect(x: 64, y: 104, width: 896, height: 896))
            line(context, glass, Self.ink, 46)
            line(context, glass, RGB(0xEAF1FF).color, 28)
            line(context, "M152 440 C 180 330 250 244 356 196", .white.opacity(0.85), 30)
            box(context, 396, 944, 632, 1012, 20, RGB(0xFF7A1A).color, line: 22)
        }
    }

    private func drawExtra(_ context: GraphicsContext) {
        switch outfit.extra {
        case .none, .wings, .scarf:
            break
        case .bowTie:
            let gold = RGB(0xE0B84C).color
            turned(context, 512, 912, pose.sway * 3) {
                shape($0, "M-14 0 L-134 -66 L-134 66 Z", gold, 22)
                shape($0, "M14 0 L134 -66 L134 66 Z", gold, 22)
                oval($0, 0, 0, 28, 28, RGB(0xF7E2A0).color, line: 20)
            }
        case .lollipop:
            turned(context, 800, 742, pose.sway * 6) {
                line($0, "M16 100 L46 256", Self.ink, 40)
                line($0, "M16 100 L46 256", .white, 18)
                oval($0, 0, 0, 104, 104, RGB(0x5CE1E6).color, line: 26)
                line($0, "M0 0 C 26 -24 48 10 24 34 C -10 62 -62 32 -58 -16 C -52 -70 22 -88 62 -48", .white, 18)
            }
        case .pencil:
            turned(context, 878, 830, 32 + pose.sway * 7) {
                shape($0, "M-32 -110 L32 -110 L32 90 L0 160 L-32 90 Z", RGB(0xFFC23D).color, 20)
                shape($0, "M-32 -156 L32 -156 L32 -110 L-32 -110 Z", RGB(0xFF7AB6).color, 20)
                fill($0, "M-12 134 L12 134 L0 160 Z", Self.ink)
            }
        case .popcorn:
            turned(context, 806, 800, pose.sway * 5) { corn in
                for (x, y): (CGFloat, CGFloat) in [(-64, -92), (0, -124), (62, -92), (-30, -78), (32, -76)] { oval(corn, x, y, 42, 38, RGB(0xFFF1C4).color, line: 18) }
                shape(corn, "M-104 -64 L104 -64 L78 150 L-78 150 Z", .white)
                fill(corn, "M-92 -52 L-50 -52 L-40 138 L-68 138 Z M-14 -52 L22 -52 L16 138 L-10 138 Z M58 -52 L92 -52 L68 138 L42 138 Z", RGB(0xE5383B).color)
            }
        }
    }

    // MARK: - Kleine Teile, die beim Antippen wegfliegen

    enum Bit { case heart, star, note, dot, sleep }

    static func draw(_ bit: Bit, in context: GraphicsContext, x: CGFloat, y: CGFloat, angle: CGFloat, scale: CGFloat, color: Color, opacity: Double) {
        var inner = context
        inner.opacity = opacity
        inner.translateBy(x: x, y: y)
        inner.rotate(by: .degrees(angle))
        inner.scaleBy(x: scale, y: scale)
        func outlined(_ path: Path) {
            inner.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 14, lineJoin: .round))
            inner.fill(path, with: .color(color))
        }
        switch bit {
        case .heart: outlined(SVG.path(heart))
        case .star: outlined(star)
        case .dot: inner.fill(Path(ellipseIn: CGRect(x: -24, y: -24, width: 48, height: 48)), with: .color(color))
        case .note:
            var path = SVG.path("M-14 26 L-14 -36 L28 -46 L28 14 L18 14 L18 -24 L-4 -18 L-4 26 Z")
            path.addEllipse(in: CGRect(x: -34, y: 14, width: 30, height: 24))
            path.addEllipse(in: CGRect(x: -2, y: 2, width: 30, height: 24))
            outlined(path)
        case .sleep:
            let letter = SVG.path("M-24 -28 L24 -28 L-24 28 L24 28")
            inner.stroke(letter, with: .color(ink), style: StrokeStyle(lineWidth: 26, lineCap: .round, lineJoin: .round))
            inner.stroke(letter, with: .color(color), style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
        }
    }
}
