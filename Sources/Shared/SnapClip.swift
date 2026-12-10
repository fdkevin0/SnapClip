import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

enum SnapClip {
    static let subsystem = "cloud.fdkevin.snapclip"
    static let appGroupIdentifier = "cloud.fdkevin.snapclip.shared"

    enum Resolution: String, CaseIterable, Identifiable, Sendable {
        case fhd = "fhd"
        case uhd4K = "4k"
        case original = "original"

        var id: Self { self }

        var maxEdge: Int? {
            switch self {
            case .fhd: 1920
            case .uhd4K: 3840
            case .original: nil
            }
        }

        var displayName: String {
            switch self {
            case .fhd: "FHD (1920 px)"
            case .uhd4K: "4K (3840 px)"
            case .original: "Original"
            }
        }
    }

    enum RAWMode: String, CaseIterable, Identifiable, Sendable {
        case previewOnly = "preview-only"
        case previewFirst = "preview-first"
        case fullRAW = "full-raw"

        var id: Self { self }

        var displayName: String {
            switch self {
            case .previewOnly: "Preview Only"
            case .previewFirst: "Preview First"
            case .fullRAW: "Full RAW"
            }
        }
    }

    struct Settings: Sendable, Equatable {
        static let `default` = Settings()

        var resolution: Resolution
        var rawMode: RAWMode

        init(resolution: Resolution = .fhd, rawMode: RAWMode = .previewOnly) {
            self.resolution = resolution
            self.rawMode = rawMode
        }

        private enum Key {
            static let resolution = "resolution"
            static let rawMode = "rawMode"
        }

        static func load(from defaults: UserDefaults = sharedDefaults()) -> Settings {
            let resolution = defaults.string(forKey: Key.resolution)
                .flatMap(Resolution.init(rawValue:)) ?? .fhd
            let rawMode = defaults.string(forKey: Key.rawMode)
                .flatMap(RAWMode.init(rawValue:)) ?? .previewOnly
            return Settings(resolution: resolution, rawMode: rawMode)
        }

        func save(to defaults: UserDefaults = sharedDefaults()) {
            defaults.set(resolution.rawValue, forKey: Key.resolution)
            defaults.set(rawMode.rawValue, forKey: Key.rawMode)
        }

        private static func sharedDefaults() -> UserDefaults {
            UserDefaults(suiteName: SnapClip.appGroupIdentifier) ?? .standard
        }
    }

    private static let logger = Logger(subsystem: subsystem, category: "Pipeline")
    private static let jpegQuality = 0.88
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])
    private static let sRGBColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static var noCacheOptions: CFDictionary {
        [kCGImageSourceShouldCache: false, kCGImageSourceShouldCacheImmediately: false] as CFDictionary
    }

    @discardableResult
    static func copyImages(at urls: [URL], settings: Settings = .default) -> Bool {
        let items: [NSPasteboardItem] = urls.compactMap { url in
            autoreleasepool {
                guard let encoded = encodeImage(at: url, settings: settings) else { return nil }
                let item = NSPasteboardItem()
                item.setData(encoded.data, forType: NSPasteboard.PasteboardType(encoded.contentType.identifier))
                return item
            }
        }
        guard !items.isEmpty else { return false }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects(items)
    }

    static func encodeImage(at url: URL, settings: Settings = .default) -> (data: Data, contentType: UTType)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, noCacheOptions),
              let typeIdentifier = CGImageSourceGetType(source) as String?,
              let detectedType = UTType(typeIdentifier),
              detectedType.conforms(to: .image) else {
            logger.error("Unsupported or unreadable file: \(url.lastPathComponent, privacy: .public)")
            return nil
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let pixelWidth = (properties?[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let pixelHeight = (properties?[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let sourceLongEdge = min(pixelWidth, pixelHeight) > 0 ? max(pixelWidth, pixelHeight) : 0
        // `CGImageSourceCreateThumbnailAtIndex` requires a non-nil max pixel size, so `.original` passes native long edge.
        let maxEdge = settings.resolution.maxEdge ?? (sourceLongEdge > 0 ? sourceLongEdge : nil)

        if detectedType.conforms(to: .rawImage) {
            return encodeRAWImage(at: url, source: source, settings: settings, sourceLongEdge: sourceLongEdge, maxEdge: maxEdge)
        }

        // Non-RAW JPEGs may embed tiny EXIF thumbnails, so always decode the full image.
        guard let image = decodeCGImage(from: source, maxEdge: maxEdge, alwaysDecode: true) else {
            logger.error("Decode failed: \(url.lastPathComponent, privacy: .public)")
            return nil
        }
        return encodeCGImage(image, sourceURL: url)
    }

    private static func encodeRAWImage(
        at url: URL,
        source: CGImageSource,
        settings: Settings,
        sourceLongEdge: Int,
        maxEdge: Int?
    ) -> (data: Data, contentType: UTType)? {
        let requiredPreviewEdge = settings.resolution.maxEdge.map { cap in
            sourceLongEdge > 0 ? min(sourceLongEdge, cap) : cap
        } ?? sourceLongEdge

        // Query embedded preview only so missing previews fall back to Metal GPU Core Image instead of CPU ImageIO.
        if settings.rawMode != .fullRAW,
           let maxEdge,
           let preview = decodeCGImage(from: source, maxEdge: maxEdge, alwaysDecode: false),
           settings.rawMode == .previewOnly || requiredPreviewEdge == 0 || max(preview.width, preview.height) >= requiredPreviewEdge {
            return encodeCGImage(preview, sourceURL: url)
        }

        guard let filter = CIRAWFilter(imageURL: url) else {
            logger.error("RAW decode failed: \(url.lastPathComponent, privacy: .public)")
            return nil
        }
        let nativeLongEdge = max(filter.nativeSize.width, filter.nativeSize.height)
        if let cap = settings.resolution.maxEdge, nativeLongEdge > Double(cap) {
            filter.scaleFactor = min(1.0, max(0.01, Float(Double(cap) / nativeLongEdge)))
        } else {
            filter.scaleFactor = 1.0
        }

        guard let outputImage = filter.outputImage,
              let jpegData = ciContext.jpegRepresentation(
                  of: outputImage,
                  colorSpace: sRGBColorSpace,
                  options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: jpegQuality]
              ) else {
            logger.error("RAW render failed: \(url.lastPathComponent, privacy: .public)")
            return nil
        }
        return (jpegData, .jpeg)
    }

    private static func decodeCGImage(from source: CGImageSource, maxEdge: Int?, alwaysDecode: Bool) -> CGImage? {
        guard let maxEdge else {
            return alwaysDecode ? CGImageSourceCreateImageAtIndex(source, 0, noCacheOptions) : nil
        }
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge,
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldCacheImmediately: false
        ]
        if alwaysDecode { options[kCGImageSourceCreateThumbnailFromImageAlways] = true }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func encodeCGImage(_ image: CGImage, sourceURL: URL) -> (data: Data, contentType: UTType)? {
        let hasAlpha = ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let contentType: UTType = hasAlpha ? .png : .jpeg
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(buffer, contentType.identifier as CFString, 1, nil) else {
            return nil
        }

        var options: [CFString: Any] = [:]
        if image.colorSpace?.name != CGColorSpace.sRGB {
            options[kCGImageDestinationOptimizeColorForSharing] = true
        }
        if contentType == .jpeg {
            options[kCGImageDestinationLossyCompressionQuality] = jpegQuality
        }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            logger.error("Encode failed: \(sourceURL.lastPathComponent, privacy: .public)")
            return nil
        }
        return (buffer as Data, contentType)
    }
}
