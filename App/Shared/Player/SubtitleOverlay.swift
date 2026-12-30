import AetherEngine
import AVFoundation
import SwiftUI

/// Zeichnet die Untertitel über das Bild. Die Engine liefert Texte (SRT, ASS, WebVTT) und
/// Bilder (PGS, DVD, DVB), überlässt das Zeichnen aber der App.
struct SubtitleOverlay: View {
    @ObservedObject var engine: AetherEngine
    @ObservedObject var clock: PlaybackClock
    let look: PlayerLook
    /// Seitenverhältnis des Videos, damit Bild-Untertitel an der richtigen Stelle sitzen.
    let videoSize: CGSize?
    /// So viele Sekunden später erscheinen die Untertitel.
    var delay = 0.0

    var body: some View {
        GeometryReader { geometry in
            let picture = pictureRect(in: geometry.size)
            let time = clock.sourceTime - delay
            let cues = engine.subtitleCues.filter { $0.startTime <= time && time < $0.endTime }

            ZStack {
                ForEach(cues) { cue in
                    if case .image(let image) = cue.body {
                        let target = targetRect(of: image, in: picture)
                        Image(decorative: image.cgImage, scale: 1)
                            .resizable()
                            .frame(width: target.width, height: target.height)
                            .position(x: target.midX, y: target.midY)
                    }
                }
                ForEach(TextRow.allCases, id: \.self) { row in
                    textStack(cues.filter { TextRow($0) == row }, fontSize: fontSize(for: geometry.size))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: row.alignment)
                        .padding(.vertical, geometry.size.height * 0.06)
                        .padding(.horizontal, geometry.size.width * 0.08)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Text

    private enum TextRow: CaseIterable {
        case top, middle, bottom

        init?(_ cue: SubtitleCue) {
            if case .image = cue.body { return nil }
            // ASS nummeriert die Ausrichtung wie ein Ziffernblock: 1 bis 3 unten, 7 bis 9 oben.
            switch cue.placement?.alignment ?? 2 {
            case 7 ... 9: self = .top
            case 4 ... 6: self = .middle
            default: self = .bottom
            }
        }

        var alignment: Alignment {
            switch self {
            case .top: .top
            case .middle: .center
            case .bottom: .bottom
            }
        }
    }

    private func textStack(_ cues: [SubtitleCue], fontSize: CGFloat) -> some View {
        VStack(spacing: 4) {
            ForEach(cues) { cue in
                SubtitleText(text: styledText(cue, fontSize: fontSize), look: look, size: fontSize)
            }
        }
    }

    private func styledText(_ cue: SubtitleCue, fontSize: CGFloat) -> AttributedString {
        guard case .richText(let runs) = cue.body else {
            return AttributedString(cue.text ?? "")
        }
        return runs.reduce(into: AttributedString()) { result, run in
            var piece = AttributedString(run.text)
            let font = Font.system(size: fontSize, weight: run.isBold ? .heavy : .semibold)
            piece.font = run.isItalic ? font.italic() : font
            if let color = run.color {
                piece.foregroundColor = Color(
                    red: Double(color.r) / 255, green: Double(color.g) / 255, blue: Double(color.b) / 255
                )
            }
            if run.isUnderlined { piece.underlineStyle = Text.LineStyle.single }
            if run.isStruckThrough { piece.strikethroughStyle = Text.LineStyle.single }
            result += piece
        }
    }

    private func fontSize(for size: CGSize) -> CGFloat {
        max(16, min(size.width, size.height) * 0.05) * look.subtitleSize
    }

    // MARK: - Bilder

    private func pictureRect(in size: CGSize) -> CGRect {
        guard let videoSize, videoSize.width > 0, videoSize.height > 0 else { return CGRect(origin: .zero, size: size) }
        let fits = min(size.width / videoSize.width, size.height / videoSize.height)
        let fills = max(size.width / videoSize.width, size.height / videoSize.height)
        let scale = engine.videoGravity == .resizeAspectFill ? fills : fits
        let width = videoSize.width * scale
        let height = videoSize.height * scale
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    /// Die Zeichenfläche einer Blu-ray ist oft höher als das beschnittene Video. Sie liegt so breit
    /// wie das Bild und senkrecht mittig darüber.
    private func targetRect(of image: SubtitleImage, in picture: CGRect) -> CGRect {
        var canvas = picture
        if image.canvasSize.width > 0, image.canvasSize.height > 0 {
            let height = picture.width * image.canvasSize.height / image.canvasSize.width
            canvas = CGRect(x: picture.minX, y: picture.midY - height / 2, width: picture.width, height: height)
        }
        return CGRect(
            x: canvas.minX + image.position.minX * canvas.width,
            y: canvas.minY + image.position.minY * canvas.height,
            width: image.position.width * canvas.width,
            height: image.position.height * canvas.height
        )
    }
}

/// Ein Untertitel in der eingestellten Farbe. Farben aus der Datei haben Vorrang.
struct SubtitleText: View {
    let text: AttributedString
    let look: PlayerLook
    let size: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(look.subtitleColor.color)
            .shadow(color: .black, radius: 1)
            .shadow(color: .black, radius: 3)
            .padding(.horizontal, look.hasSubtitleBox ? 10 : 0)
            .padding(.vertical, look.hasSubtitleBox ? 4 : 0)
            .background(.black.opacity(look.hasSubtitleBox ? 0.65 : 0), in: RoundedRectangle(cornerRadius: 6))
    }
}
