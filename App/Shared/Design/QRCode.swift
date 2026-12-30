import CoreImage.CIFilterBuiltins
import SwiftUI

/// QR-Code auf hellem Grund, damit ihn jede Kamera erkennt, auch bei dunklen Stilen.
struct QRCode: View {
    let text: String
    let label: String
    var size: CGFloat = 340

    var body: some View {
        if let image = Self.image(of: text) {
            Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                .padding(size * 0.09)
                .frame(width: size, height: size)
                .background(.white, in: RoundedRectangle(cornerRadius: 20))
                .accessibilityElement()
                .accessibilityLabel(label)
        }
    }

    private static func image(of text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
