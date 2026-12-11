import CoreGraphics
import Foundation
import ImageIO
import JMAPKit
import JMAPTestSupport
import Testing
import UniformTypeIdentifiers

@testable import PLMailCore

@Suite("Sending images at a smaller size")
struct ImageScalingTests {
    /// A landscape-stored JPEG that says "rotate 90°" and carries a position,
    /// the shape a phone photo arrives in.
    private func photo(width: Int = 3000, height: Int = 2000, type: UTType = .jpeg) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0.6, green: 0.3, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = context.makeImage()!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, type.identifier as CFString, 1, nil)!
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 52.5],
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    private func properties(_ data: Data) -> [CFString: Any] {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
    }

    @Test("medium is 1280 on the longest side, rotated upright, with no position")
    func medium() throws {
        let scaled = try #require(
            ImageScaling.scale(data: photo(), type: "image/jpeg", name: "a.jpg", to: .medium))
        let props = properties(scaled.data)
        #expect(props[kCGImagePropertyPixelWidth] as? Int == 853)
        #expect(props[kCGImagePropertyPixelHeight] as? Int == 1280)
        #expect(props[kCGImagePropertyGPSDictionary] == nil)
        #expect((props[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
        #expect(scaled.type == "image/jpeg")
        #expect(scaled.name == "a.jpg")
    }

    @Test("an image already inside the box, Original, and GIF stay as they are")
    func untouched() {
        #expect(
            ImageScaling.scale(
                data: photo(width: 600, height: 400), type: "image/jpeg", name: "s.jpg", to: .small)
                == nil)
        #expect(
            ImageScaling.scale(data: photo(), type: "image/jpeg", name: "a.jpg", to: .original)
                == nil)
        #expect(
            ImageScaling.scale(data: photo(), type: "image/gif", name: "a.gif", to: .small) == nil)
    }

    @Test("PNG stays PNG, HEIC is sent as JPEG")
    func formats() throws {
        let png = try #require(
            ImageScaling.scale(
                data: photo(type: .png), type: "image/png", name: "p.png", to: .small))
        #expect(png.type == "image/png")
        let heic = try #require(
            ImageScaling.scale(data: photo(), type: "image/heic", name: "IMG_1.HEIC", to: .small))
        #expect(heic.type == "image/jpeg")
        #expect(heic.name == "IMG_1.jpg")
    }
}

@Suite("The composer's image size")
@MainActor
struct ComposeImageSizeTests {
    private func model() -> ComposeModel {
        ComposeModel(
            kind: .new,
            accountKey: "nas.local/1",
            accountID: AccountID("1"),
            client: JMAPClient(
                discoveryURL: URL(string: "https://nas.local/.well-known/jmap")!,
                credential: .appPassword("plmail_test"),
                transport: MockTransport { request in (Data(), MockTransport.response(for: request))
                }),
            store: SyncStore(modelContainer: MailStack.makeContainer(inMemory: true)),
            outbox: Outbox(serverID: "test-\(UUID().uuidString)"),
            contacts: NoImageContacts()
        )
    }

    private func jpeg(_ width: Int, _ height: Int) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    @Test("a size applies to images picked before and after, and Original puts them back")
    func roundTrip() {
        let model = model()
        let picked = jpeg(3000, 2000)
        model.attach(name: "a.jpg", type: "image/jpeg", data: picked)
        model.attach(name: "notes.txt", type: "text/plain", data: Data("hi".utf8))
        #expect(model.hasImages)

        model.setImageSize(.small)
        model.attach(name: "b.jpg", type: "image/jpeg", data: jpeg(2400, 2400))
        let images = model.attachments.filter(\.isImage)
        #expect(images.allSatisfy { $0.size < 200_000 })
        #expect(model.attachments[1].data == Data("hi".utf8))

        model.setImageSize(.original)
        #expect(model.attachments[0].data == picked)
    }
}

private struct NoImageContacts: ContactSource {
    func addresses(matching fragment: String) async -> [EmailAddress] { [] }
}
