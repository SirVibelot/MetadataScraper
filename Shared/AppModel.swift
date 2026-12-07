import CoreGraphics
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
import Photos
#elseif os(macOS)
import AppKit
#endif

/// A file the share sheet should offer (iOS).
struct ShareFile: Identifiable {
    let id = UUID()
    let url: URL
}

@Observable
final class AppModel {
    var item: MediaItem?
    var thumbnail: CGImage?
    var stripOption: StripOption = .keepAll
    var isWorking = false
    var errorMessage: String?
    var statusMessage: String?
    var shareFile: ShareFile?

    // MARK: - Opening

    /// A file picked from Files / Finder or dropped on the window.
    func open(fileURL: URL) async {
        await run {
            let accessing = fileURL.startAccessingSecurityScopedResource()
            defer { if accessing { fileURL.stopAccessingSecurityScopedResource() } }
            let local = try Inbox.copy(fileURL)
            try await self.load(local, name: fileURL.lastPathComponent)
        }
    }

    /// An image or video picked from the photo library.
    func open(pickerItem: PhotosPickerItem) async {
        await run {
            guard let picked = try await pickerItem.loadTransferable(type: PickedMedia.self) else {
                throw MediaError.unreadable
            }
            try await self.load(picked.url, name: picked.url.lastPathComponent)
        }
    }

    private func load(_ url: URL, name: String) async throws {
        let item = try await MetadataReader.read(url: url, originalName: name)
        self.item = item
        self.thumbnail = await MetadataReader.thumbnail(for: item)
        self.stripOption = .keepAll
        self.statusMessage = nil
    }

    // MARK: - Saving

    #if os(iOS)
    func saveToPhotos() async {
        guard let item else { return }
        await run {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else { throw MediaError.photosAccessDenied }
            let file = try await MediaExporter.makeCopy(of: item, option: self.stripOption)
            try await PhotoLibrary.add(file, kind: item.kind)
            self.statusMessage = "Saved to your photo library."
        }
    }

    func shareCopy() async {
        guard let item else { return }
        await run {
            let file = try await MediaExporter.makeCopy(of: item, option: self.stripOption)
            self.shareFile = ShareFile(url: file)
        }
    }

    func shareJSON() async {
        guard let item else { return }
        await run {
            self.shareFile = ShareFile(url: try MediaExporter.writeJSON(for: item))
        }
    }
    #endif

    #if os(macOS)
    func saveCopyAs() async {
        guard let item else { return }
        await run {
            let file = try await MediaExporter.makeCopy(of: item, option: self.stripOption)
            if try self.runSavePanel(for: file, type: item.contentType) {
                self.statusMessage = "Saved \(file.lastPathComponent)."
            }
        }
    }

    func saveJSONAs() async {
        guard let item else { return }
        await run {
            let file = try MediaExporter.writeJSON(for: item)
            if try self.runSavePanel(for: file, type: .json) {
                self.statusMessage = "Saved \(file.lastPathComponent)."
            }
        }
    }

    /// What the thumbnail hands to Finder when dragged out. The copy is only made when the
    /// user drops it somewhere, using the "When saving" option chosen at the time of the drag.
    func dragProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        guard let item else { return provider }
        let option = stripOption
        provider.suggestedName = item.baseName + option.fileSuffix
        provider.registerFileRepresentation(
            forTypeIdentifier: item.contentType.identifier, fileOptions: [], visibility: .all
        ) { completion in
            Task { @MainActor in
                do {
                    let file = try await MediaExporter.makeCopy(of: item, option: option)
                    completion(file, false, nil)
                } catch {
                    completion(nil, false, error)
                }
            }
            return nil
        }
        return provider
    }

    /// Asks where to save, then copies `file` there. Returns false if the user cancelled.
    private func runSavePanel(for file: URL, type: UTType) throws -> Bool {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.lastPathComponent
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return false }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: file, to: destination)
        return true
    }
    #endif

    // MARK: - Helpers

    private func run(_ work: () async throws -> Void) async {
        isWorking = true
        statusMessage = nil
        defer { isWorking = false }
        do {
            try await work()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Receives files from the photo picker, copied somewhere the app owns.
nonisolated struct PickedMedia: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            PickedMedia(url: try Inbox.copy(received.file))
        }
        FileRepresentation(importedContentType: .image) { received in
            PickedMedia(url: try Inbox.copy(received.file))
        }
    }
}

nonisolated enum Inbox {
    /// Copies a file into a fresh folder in the temporary directory, keeping its name.
    static func copy(_ url: URL) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Inbox", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: destination)
        return destination
    }
}

#if os(iOS)
nonisolated enum PhotoLibrary {
    static func add(_ file: URL, kind: MediaKind) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = file.lastPathComponent
            request.addResource(with: kind == .image ? .photo : .video, fileURL: file, options: options)
        }
    }
}
#endif
