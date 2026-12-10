import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// A QR code to show on screen or save, so a phone can scan a link or text
/// from the Mac.
public enum QRCodeImage {
    /// What a QR code holds at most with medium error correction, in bytes.
    public static let maxBytes = 2331

    /// Black on white with the four-module quiet zone scanners expect, each
    /// module a whole number of pixels so its edges stay sharp, at least
    /// `minimumSide` pixels wide. Nil for empty or too long text.
    public static func make(_ text: String, minimumSide: Int = 1024) -> CGImage? {
        let data = Data(text.utf8)
        guard !data.isEmpty, data.count <= maxBytes else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let code = filter.outputImage else { return nil }
        // Core Image leaves one module of margin; three more make the four
        // the standard asks for.
        let modules = code.extent.width + 6
        let scale = max(1, (CGFloat(minimumSide) / modules).rounded(.up))
        let side = modules * scale
        let placed = code.transformed(by: CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: 3, y: 3))
        let white = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: side, height: side))
        return CIContext().createCGImage(placed.composited(over: white), from: white.extent)
    }
}
