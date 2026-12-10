import CoreImage
import Foundation
import Vision

/// A code found in a picture.
public struct ScannedCode: Equatable, Sendable {
    public var payload: String
    /// The kind of code as people call it: "QR", "EAN-13", "PDF417"…
    public var symbology: String
    /// Where it is, in pixels from the top left of the picture.
    public var bounds: CGRect

    public init(payload: String, symbology: String, bounds: CGRect) {
        self.payload = payload
        self.symbology = symbology
        self.bounds = bounds
    }
}

/// Reads the codes in a picture: a whole screen, an image file or a camera
/// frame. Nothing leaves the Mac.
///
/// Two readers run side by side. On a 5K screen Vision reads only QR codes
/// of about 160 px and up, since it works on a smaller copy of the picture,
/// while Core Image's QR detector reads codes down to 45 px at full size in
/// about the same 40 ms. Vision reads every other kind: Aztec, Data Matrix,
/// PDF417, EAN and UPC, Code 128 and the rest.
public enum CodeReader {
    public static func read(_ image: CGImage) -> [ScannedCode] {
        read(CIImage(cgImage: image))
    }

    public static func read(_ picture: CIImage) -> [ScannedCode] {
        let extent = picture.extent.integral
        guard extent.width >= 1, extent.height >= 1 else { return [] }
        let image = picture.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        let (width, height) = (extent.width, extent.height)
        nonisolated(unsafe) var qr: [ScannedCode] = []
        nonisolated(unsafe) var other: [ScannedCode] = []
        DispatchQueue.concurrentPerform(iterations: 2) { index in
            if index == 0 {
                let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
                qr = (detector?.features(in: image) ?? []).compactMap { feature in
                    guard let code = feature as? CIQRCodeFeature, let text = code.messageString, !text.isEmpty else { return nil }
                    // Core Image counts from the bottom left.
                    let box = code.bounds
                    return ScannedCode(payload: text, symbology: "QR",
                                       bounds: CGRect(x: box.minX, y: height - box.maxY, width: box.width, height: box.height))
                }
            } else {
                let request = VNDetectBarcodesRequest()
                try? VNImageRequestHandler(ciImage: image).perform([request])
                other = (request.results ?? []).compactMap { observation in
                    guard let text = observation.payloadStringValue, !text.isEmpty else { return nil }
                    let box = observation.boundingBox
                    return ScannedCode(payload: text, symbology: name(of: observation.symbology),
                                       bounds: CGRect(x: box.minX * width, y: (1 - box.maxY) * height,
                                                      width: box.width * width, height: box.height * height))
                }
            }
        }
        // A QR code both readers found is kept once.
        let codes = qr + other.filter { code in !qr.contains { $0.payload == code.payload && $0.bounds.intersects(code.bounds) } }
        return readingOrder(codes).map { codes[$0] }
    }

    /// The codes' indices in reading order: rows from the top, each left to
    /// right. A code joins a row when it starts above the middle of the row's
    /// first code, so codes a few pixels apart in height stay in line.
    public static func readingOrder(_ codes: [ScannedCode]) -> [Int] {
        var rows: [[Int]] = []
        for index in codes.indices.sorted(by: { codes[$0].bounds.minY < codes[$1].bounds.minY }) {
            if let first = rows.last?.first, codes[index].bounds.minY < codes[first].bounds.midY {
                rows[rows.count - 1].append(index)
            } else {
                rows.append([index])
            }
        }
        return rows.flatMap { $0.sorted { codes[$0].bounds.minX < codes[$1].bounds.minX } }
    }

    /// Reads a part of `image` (pixels, from the top left), enlarged first so
    /// that a code too small for a whole-screen read still has enough pixels.
    /// A code of about one pixel a module comes out of the enlargement too
    /// soft for either reader at some scales; turned to pure black and white
    /// it reads at all of them, so that is the second try.
    /// The codes' bounds are given in the whole picture.
    public static func read(_ image: CGImage, in region: CGRect) -> [ScannedCode] {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let region = region.integral.intersection(full)
        guard region.width >= 8, region.height >= 8 else { return [] }
        let scale = min(4, max(1, 1200 / min(region.width, region.height)))
        let flipped = CGRect(x: region.minX, y: full.height - region.maxY, width: region.width, height: region.height)
        var picture = CIImage(cgImage: image).cropped(to: flipped)
            .transformed(by: CGAffineTransform(translationX: -flipped.minX, y: -flipped.minY))
        if scale > 1 {
            picture = picture.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale])
        }
        var codes = read(picture)
        if codes.isEmpty {
            codes = read(picture.applyingFilter("CIColorThreshold", parameters: ["inputThreshold": 0.5]))
        }
        return codes.map { code in
            var code = code
            code.bounds = CGRect(x: region.minX + code.bounds.minX / scale, y: region.minY + code.bounds.minY / scale,
                                 width: code.bounds.width / scale, height: code.bounds.height / scale)
            return code
        }
    }

    static func name(of symbology: VNBarcodeSymbology) -> String {
        switch symbology {
        case .qr: "QR"
        case .microQR: "Micro QR"
        case .aztec: "Aztec"
        case .dataMatrix: "Data Matrix"
        case .pdf417: "PDF417"
        case .microPDF417: "MicroPDF417"
        case .ean13: "EAN-13"
        case .ean8: "EAN-8"
        case .upce: "UPC-E"
        case .code128: "Code 128"
        case .code39, .code39Checksum, .code39FullASCII, .code39FullASCIIChecksum: "Code 39"
        case .code93, .code93i: "Code 93"
        case .itf14: "ITF-14"
        case .i2of5, .i2of5Checksum: "Interleaved 2 of 5"
        case .codabar: "Codabar"
        case .gs1DataBar, .gs1DataBarExpanded, .gs1DataBarLimited: "GS1 DataBar"
        case .msiPlessey: "MSI Plessey"
        default: "Barcode"
        }
    }
}
