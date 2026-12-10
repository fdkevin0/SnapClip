import AppKit
import Foundation
import os
import UniformTypeIdentifiers

final class ActionRequestHandler: NSObject, NSExtensionRequestHandling {
    private static let logger = Logger(subsystem: SnapClip.subsystem, category: "QuickAction")

    func beginRequest(with context: NSExtensionContext) {
        let settings = SnapClip.Settings.load()
        nonisolated(unsafe) let extensionContext = context
        nonisolated(unsafe) let providers = context.inputItems
            .compactMap { ($0 as? NSExtensionItem)?.attachments }
            .flatMap { $0 }

        Task {
            defer { extensionContext.completeRequest(returningItems: nil) }

            var urls: [URL] = []
            for provider in providers {
                if let url = await Self.loadURL(from: provider) {
                    urls.append(url)
                }
            }
            guard !urls.isEmpty else { return }

            let scopedURLs = urls.filter { $0.startAccessingSecurityScopedResource() }
            defer { scopedURLs.forEach { $0.stopAccessingSecurityScopedResource() } }

            if !SnapClip.copyImages(at: urls, settings: settings) {
                await MainActor.run { NSSound.beep() }
            }
        }
    }

    private static func loadURL(from provider: NSItemProvider) async -> URL? {
        // Finder registers each file under its content UTI (e.g. `com.panasonic.rw2-raw-image`) rather than `public.file-url`,
        // so `loadObject(ofClass: URL.self)` fails; `loadItem` returns the file URL for that UTI.
        let typeIdentifier = provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            ? UTType.fileURL.identifier
            : provider.registeredTypeIdentifiers.first
        guard let typeIdentifier else { return nil }

        nonisolated(unsafe) let itemProvider = provider
        return await withCheckedContinuation { continuation in
            itemProvider.loadItem(forTypeIdentifier: typeIdentifier) { item, error in
                if let error {
                    Self.logger.error("Attachment load failed: \(error.localizedDescription, privacy: .public)")
                }
                let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                continuation.resume(returning: url)
            }
        }
    }
}
