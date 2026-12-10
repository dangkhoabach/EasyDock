import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Testing
@testable import EasyDockCore

@Suite struct CodeReaderTests {
    /// A screen-sized picture, light gray like a window, with codes drawn at
    /// the given rectangles (pixels from the top left).
    private func screen(width: Int = 5120, height: Int = 2880, smooth: Bool = false, _ codes: [(CGImage, CGRect)]) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(gray: 0.93, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = smooth ? .high : .none
        for (image, rect) in codes {
            context.draw(image, in: CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
        }
        return context.makeImage()!
    }

    private func code128(_ text: String) -> CGImage {
        let filter = CIFilter.code128BarcodeGenerator()
        filter.message = Data(text.utf8)
        filter.quietSpace = 10
        let image = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 4, y: 4))
        return CIContext().createCGImage(image, from: image.extent)!
    }

    @Test func aGeneratedCodeReadsBackWithItsPlace() throws {
        let image = try #require(QRCodeImage.make("https://example.com/hello", minimumSide: 300))
        #expect(image.width >= 300 && image.width == image.height)
        let picture = screen(width: 1600, height: 1000, [(image, CGRect(x: 400, y: 200, width: 300, height: 300))])
        let codes = CodeReader.read(picture)
        #expect(codes.count == 1)
        let code = try #require(codes.first)
        #expect(code.payload == "https://example.com/hello")
        #expect(code.symbology == "QR")
        // The code without its quiet zone sits inside the drawn square.
        #expect(CGRect(x: 390, y: 190, width: 320, height: 320).contains(code.bounds))
        #expect(code.bounds.width > 200)
    }

    @Test func smallCodesAreFoundOnAWhole5KScreen() throws {
        let sizes: [CGFloat] = [400, 160, 90, 60]
        var x: CGFloat = 200
        var placed: [(CGImage, CGRect)] = []
        for size in sizes {
            let image = try #require(QRCodeImage.make("size \(Int(size)) " + String(repeating: "x", count: 30), minimumSide: Int(size)))
            placed.append((image, CGRect(x: x, y: 1200, width: size, height: size)))
            x += size + 300
        }
        let found = Set(CodeReader.read(screen(placed)).map(\.payload))
        for size in sizes {
            #expect(found.contains("size \(Int(size)) " + String(repeating: "x", count: 30)), "missed the \(Int(size)) px code")
        }
    }

    @Test func otherKindsOfCodeAreReadToo() throws {
        let barcode = code128("EASYDOCK-128")
        let picture = screen(width: 1600, height: 1000, [(barcode, CGRect(x: 300, y: 300, width: CGFloat(barcode.width), height: CGFloat(barcode.height)))])
        let code = try #require(CodeReader.read(picture).first)
        #expect(code.payload == "EASYDOCK-128")
        #expect(code.symbology == "Code 128")
    }

    @Test func aPartIsEnlargedAndItsCodesPlacedInTheWholePicture() throws {
        // Two pixels a module, the smallest a screen shows.
        let image = try #require(QRCodeImage.make("tiny", minimumSide: 58))
        let rect = CGRect(x: 3000, y: 2000, width: CGFloat(image.width), height: CGFloat(image.height))
        let picture = screen([(image, rect)])
        let codes = CodeReader.read(picture, in: CGRect(x: 2950, y: 1950, width: 140, height: 140))
        let code = try #require(codes.first)
        #expect(code.payload == "tiny")
        #expect(rect.insetBy(dx: -4, dy: -4).contains(code.bounds))
        #expect(CodeReader.read(picture, in: CGRect(x: 0, y: 0, width: 400, height: 400)).isEmpty)
        #expect(CodeReader.read(picture, in: CGRect(x: 6000, y: 0, width: 400, height: 400)).isEmpty)
    }

    @Test func aBlurredCodeOfAboutAPixelAModuleIsReadFromItsArea() throws {
        // One pixel a module, shown a little larger by a viewer that smooths it.
        let image = try #require(QRCodeImage.make("https://example.com/tiny-code-test", minimumSide: 1))
        let side = (CGFloat(image.width) * 1.25).rounded()
        let rect = CGRect(x: 680, y: 600, width: side, height: side)
        let picture = screen(width: 2560, height: 1440, smooth: true, [(image, rect)])
        #expect(CodeReader.read(picture).isEmpty)
        for area in [CGRect(x: 600, y: 480, width: 240, height: 260), CGRect(x: 640, y: 560, width: 120, height: 120),
                     CGRect(x: 500, y: 400, width: 400, height: 400)] {
            #expect(CodeReader.read(picture, in: area).first?.payload == "https://example.com/tiny-code-test", "\(area)")
        }
    }

    @Test func codesComeInReadingOrder() {
        func code(_ name: String, _ x: CGFloat, _ y: CGFloat) -> ScannedCode {
            ScannedCode(payload: name, symbology: "QR", bounds: CGRect(x: x, y: y, width: 100, height: 100))
        }
        // A row whose codes sit a few pixels apart in height, then a second row.
        let codes = [code("b", 300, 98), code("d", 100, 400), code("a", 100, 104), code("c", 500, 100), code("e", 300, 380)]
        #expect(CodeReader.readingOrder(codes).map { codes[$0].payload } == ["a", "b", "c", "d", "e"])
    }

    @Test func tooMuchTextMakesNoCode() {
        #expect(QRCodeImage.make("") == nil)
        #expect(QRCodeImage.make(String(repeating: "a", count: QRCodeImage.maxBytes + 1)) == nil)
        #expect(QRCodeImage.make(String(repeating: "a", count: QRCodeImage.maxBytes)) != nil)
    }
}
