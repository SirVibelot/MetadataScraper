import Foundation
import UniformTypeIdentifiers

enum MediaKind: String, Sendable {
    case image
    case video
}

struct MetadataEntry: Identifiable, Hashable, Sendable {
    let id = UUID()
    let key: String
    let value: String
}

struct MetadataSection: Identifiable, Hashable, Sendable {
    let id = UUID()
    let title: String
    var entries: [MetadataEntry]
}

/// A picked image or video, copied into the app's temporary folder, plus the metadata read from it.
struct MediaItem: Identifiable, Sendable {
    let id = UUID()
    /// Local working copy the app owns.
    let url: URL
    /// File name as the user knows it.
    let originalName: String
    let kind: MediaKind
    let contentType: UTType
    var sections: [MetadataSection]
    var hasLocation: Bool

    var baseName: String { (originalName as NSString).deletingPathExtension }
    var fileExtension: String { url.pathExtension }
}

/// What to do with the metadata when saving a copy.
enum StripOption: String, CaseIterable, Identifiable, Sendable {
    case keepAll
    case removeLocation
    case removeAll

    var id: Self { self }

    var label: String {
        switch self {
        case .keepAll: "Keep all metadata"
        case .removeLocation: "Remove location"
        case .removeAll: "Remove all metadata"
        }
    }

    /// Appended to the saved file's name so it doesn't clash with the original.
    var fileSuffix: String {
        switch self {
        case .keepAll: ""
        case .removeLocation: " (no location)"
        case .removeAll: " (no metadata)"
        }
    }
}

enum MediaError: LocalizedError {
    case unsupportedFile
    case unreadable
    case exportFailed(String)
    case photosAccessDenied

    var errorDescription: String? {
        switch self {
        case .unsupportedFile: "That file isn't an image or video this app can read."
        case .unreadable: "The file couldn't be read."
        case .exportFailed(let reason): "Saving failed: \(reason)"
        case .photosAccessDenied: "The app doesn't have permission to add to your photo library. You can allow it in Settings › Privacy › Photos."
        }
    }
}
