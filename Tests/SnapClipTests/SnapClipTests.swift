import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@Suite("SnapClip Tests")
struct SnapClipTests {

    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(component: "SnapClipTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    private func withIsolatedUserDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suiteName = "cloud.fdkevin.snapclip.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        try body(defaults)
    }

    private func makeTestImageURL(
        in directory: URL,
        name: String,
        width: Int,
        height: Int,
        contentType: UTType,
        colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!,
        alphaInfo: CGImageAlphaInfo = .noneSkipLast,
        fillAlpha: CGFloat = 1.0,
        orientation: UInt32? = nil
    ) throws -> URL {
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | alphaInfo.rawValue
        ))
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.85, alpha: fillAlpha)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))

        let url = directory.appending(component: name, directoryHint: .notDirectory)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, contentType.identifier as CFString, 1, nil))
        let properties: CFDictionary? = orientation.map { [kCGImagePropertyOrientation: $0] as CFDictionary }
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), properties)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func inspectEncodedImage(_ data: Data) throws -> (width: Int, height: Int, profile: String) {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try #require(properties[kCGImagePropertyPixelWidth] as? Int)
        let height = try #require(properties[kCGImagePropertyPixelHeight] as? Int)
        let profile = (properties[kCGImagePropertyProfileName] as? String ?? "").lowercased()
        return (width, height, profile)
    }

    @Test("Persists settings with FHD + Preview Only defaults and ignores invalid values")
    func persistsSettingsAndFallsBackToDefaults() throws {
        try withIsolatedUserDefaults { defaults in
            #expect(SnapClip.Settings.load(from: defaults) == SnapClip.Settings(resolution: .fhd, rawMode: .previewOnly))

            let custom = SnapClip.Settings(resolution: .uhd4K, rawMode: .previewFirst)
            custom.save(to: defaults)
            #expect(SnapClip.Settings.load(from: defaults) == custom)

            let originalFull = SnapClip.Settings(resolution: .original, rawMode: .fullRAW)
            originalFull.save(to: defaults)
            #expect(SnapClip.Settings.load(from: defaults) == originalFull)

            defaults.set("invalid-res", forKey: "resolution")
            defaults.set("invalid-raw", forKey: "rawMode")
            #expect(SnapClip.Settings.load(from: defaults) == .default)
        }
    }

    @Test("Downscales to FHD/4K, preserves Original size, and never upscales smaller images")
    func scalesWithoutUpscaling() throws {
        try withTemporaryDirectory { directory in
            let url6K = try makeTestImageURL(in: directory, name: "large_6k.jpg", width: 6000, height: 4000, contentType: .jpeg)

            let encoded4K = try #require(SnapClip.encodeImage(at: url6K, settings: .init(resolution: .uhd4K)))
            let info4K = try inspectEncodedImage(encoded4K.data)
            #expect(encoded4K.contentType == .jpeg)
            #expect(info4K.width == 3840)
            #expect(info4K.height == 2560)

            let encodedOriginal = try #require(SnapClip.encodeImage(at: url6K, settings: .init(resolution: .original)))
            let infoOriginal = try inspectEncodedImage(encodedOriginal.data)
            #expect(infoOriginal.width == 6000)
            #expect(infoOriginal.height == 4000)

            let url4K = try makeTestImageURL(in: directory, name: "uhd_4k.jpg", width: 3840, height: 2160, contentType: .jpeg)
            let encodedFHD = try #require(SnapClip.encodeImage(at: url4K, settings: .init(resolution: .fhd)))
            let infoFHD = try inspectEncodedImage(encodedFHD.data)
            #expect(infoFHD.width == 1920)
            #expect(infoFHD.height == 1080)

            let urlSmall = try makeTestImageURL(in: directory, name: "small.jpg", width: 2048, height: 1365, contentType: .jpeg)
            let encodedSmall = try #require(SnapClip.encodeImage(at: urlSmall, settings: .init(resolution: .uhd4K)))
            let infoSmall = try inspectEncodedImage(encodedSmall.data)
            #expect(infoSmall.width == 2048)
            #expect(infoSmall.height == 1365)
        }
    }

    @Test("Preserves PNG for alpha images and converts opaque PNG to JPEG")
    func handlesAlphaAndOpaquePNG() throws {
        try withTemporaryDirectory { directory in
            let alphaURL = try makeTestImageURL(
                in: directory,
                name: "transparent.png",
                width: 2400,
                height: 1200,
                contentType: .png,
                alphaInfo: .premultipliedLast,
                fillAlpha: 0.8
            )
            let encodedAlpha = try #require(SnapClip.encodeImage(at: alphaURL, settings: .init(resolution: .fhd)))
            let alphaInfo = try inspectEncodedImage(encodedAlpha.data)
            #expect(encodedAlpha.contentType == .png)
            #expect(alphaInfo.width == 1920)
            #expect(alphaInfo.height == 960)

            let opaqueURL = try makeTestImageURL(in: directory, name: "opaque.png", width: 1200, height: 800, contentType: .png)
            let encodedOpaque = try #require(SnapClip.encodeImage(at: opaqueURL, settings: .init(resolution: .fhd)))
            #expect(encodedOpaque.contentType == .jpeg)
        }
    }

    @Test("Converts Display P3 to sRGB and bakes EXIF orientation for scaled and original output")
    func convertsColorSpaceAndOrientation() throws {
        try withTemporaryDirectory { directory in
            let displayP3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
            let p3URL = try makeTestImageURL(in: directory, name: "p3.jpg", width: 1600, height: 1200, contentType: .jpeg, colorSpace: displayP3)
            let encodedP3 = try #require(SnapClip.encodeImage(at: p3URL, settings: .init(resolution: .uhd4K)))
            let p3Info = try inspectEncodedImage(encodedP3.data)
            #expect(p3Info.width == 1600)
            #expect(p3Info.height == 1200)
            #expect(p3Info.profile.contains("srgb"))

            let rotatedURL = try makeTestImageURL(in: directory, name: "rotated.jpg", width: 2400, height: 1600, contentType: .jpeg, orientation: 6)
            let encodedRotatedFHD = try #require(SnapClip.encodeImage(at: rotatedURL, settings: .init(resolution: .fhd)))
            let rotatedFHDInfo = try inspectEncodedImage(encodedRotatedFHD.data)
            #expect(rotatedFHDInfo.width == 1280)
            #expect(rotatedFHDInfo.height == 1920)

            let encodedRotatedOriginal = try #require(SnapClip.encodeImage(at: rotatedURL, settings: .init(resolution: .original)))
            let rotatedOriginalInfo = try inspectEncodedImage(encodedRotatedOriginal.data)
            #expect(rotatedOriginalInfo.width == 1600)
            #expect(rotatedOriginalInfo.height == 2400)
        }
    }

    @Test("Detects format by content and rejects unreadable or non-image files")
    func detectsContentAndRejectsInvalidFiles() throws {
        try withTemporaryDirectory { directory in
            let misnamedPNG = try makeTestImageURL(
                in: directory,
                name: "actually_png.jpg",
                width: 800,
                height: 600,
                contentType: .png,
                alphaInfo: .premultipliedLast,
                fillAlpha: 0.8
            )
            #expect(SnapClip.encodeImage(at: misnamedPNG, settings: .init(resolution: .uhd4K))?.contentType == .png)

            let extensionless = try makeTestImageURL(in: directory, name: "no_extension", width: 1000, height: 500, contentType: .jpeg)
            #expect(SnapClip.encodeImage(at: extensionless, settings: .init(resolution: .uhd4K))?.contentType == .jpeg)

            let missingURL = directory.appending(component: "missing.jpg", directoryHint: .notDirectory)
            #expect(SnapClip.encodeImage(at: missingURL, settings: .init(resolution: .uhd4K)) == nil)

            let textURL = directory.appending(component: "notes.txt", directoryHint: .notDirectory)
            try Data("not an image".utf8).write(to: textURL)
            #expect(SnapClip.encodeImage(at: textURL, settings: .init(resolution: .uhd4K)) == nil)
        }
    }
}
