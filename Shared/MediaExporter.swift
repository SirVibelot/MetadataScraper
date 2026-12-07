import AVFoundation
import Foundation
import ImageIO

/// Writes a copy of a media file, keeping or stripping its metadata.
enum MediaExporter {

    /// A fresh folder in the temporary directory for one exported file.
    private static func outputURL(named name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Exports", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(name)
    }

    static func makeCopy(of item: MediaItem, option: StripOption) async throws -> URL {
        let name = item.baseName + option.fileSuffix + "." + item.fileExtension
        let output = try outputURL(named: name)

        if option == .keepAll {
            try FileManager.default.copyItem(at: item.url, to: output)
            return output
        }

        switch item.kind {
        case .image: try writeImage(from: item.url, to: output, option: option)
        case .video: try await writeVideo(from: item.url, to: output, option: option)
        }
        return output
    }

    static func writeJSON(for item: MediaItem) throws -> URL {
        let output = try outputURL(named: item.baseName + " metadata.json")
        try MetadataReader.jsonData(for: item).write(to: output)
        return output
    }

    // MARK: - Images

    /// Dictionaries that only describe the photo's origin, never how to draw it.
    private static let originDictionaries: [CFString] = [
        kCGImagePropertyExifDictionary, kCGImagePropertyExifAuxDictionary, kCGImagePropertyGPSDictionary,
        kCGImagePropertyTIFFDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyMakerAppleDictionary,
        kCGImageProperty8BIMDictionary, kCGImagePropertyDNGDictionary, kCGImagePropertyCIFFDictionary,
        kCGImagePropertyMakerCanonDictionary, kCGImagePropertyMakerNikonDictionary,
        kCGImagePropertyMakerFujiDictionary, kCGImagePropertyMakerOlympusDictionary,
        kCGImagePropertyMakerPentaxDictionary, kCGImagePropertyMakerMinoltaDictionary,
    ]

    /// Tags an encoder writes on its own; harmless to leave in a "no metadata" copy.
    private static let structuralTags: Set<String> = [
        "Orientation", "PixelXDimension", "PixelYDimension", "ColorSpace",
        "XResolution", "YResolution", "ResolutionUnit", "TileWidth", "TileLength",
    ]

    /// Tries the gentlest way first (no recompression) and checks the result,
    /// falling back to re-encoding the pixels if any metadata survived.
    static func writeImage(from input: URL, to output: URL, option: StripOption) throws {
        guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
              let type = CGImageSourceGetType(source),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { throw MediaError.unreadable }

        let attempts: [() -> Bool] = [
            { copyLosslessly(source: source, type: type, props: props, to: output, option: option) },
            { addFromSource(source: source, type: type, props: props, to: output, option: option) },
            { reencode(source: source, type: type, props: props, to: output, option: option) },
        ]
        for attempt in attempts {
            try? FileManager.default.removeItem(at: output)
            if attempt(), isClean(output, option: option) { return }
        }
        try? FileManager.default.removeItem(at: output)
        throw MediaError.exportFailed("the metadata couldn't be removed from this image")
    }

    /// Copies the compressed image data as-is and replaces the metadata (works for JPEG).
    private static func copyLosslessly(
        source: CGImageSource, type: CFString, props: [CFString: Any], to output: URL, option: StripOption
    ) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(output as CFURL, type, 1, nil) else { return false }
        var options: [CFString: Any] = [kCGImageDestinationMergeMetadata: false]
        switch option {
        case .keepAll:
            return false
        case .removeLocation:
            options[kCGImageDestinationMetadata] = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
            options[kCGImageMetadataShouldExcludeGPS] = true
        case .removeAll:
            // Start from nothing, but keep orientation so the picture isn't shown sideways.
            let empty = CGImageMetadataCreateMutable()
            if let orientation = props[kCGImagePropertyOrientation] {
                CGImageMetadataSetValueMatchingImageProperty(
                    empty, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFOrientation, orientation as CFTypeRef)
            }
            options[kCGImageDestinationMetadata] = empty
            options[kCGImageMetadataShouldExcludeXMP] = true
            options[kCGImageMetadataShouldExcludeGPS] = true
        }
        return CGImageDestinationCopyImageSource(dest, source, options as CFDictionary, nil)
    }

    /// Writes the image from the source with the unwanted dictionaries removed.
    private static func addFromSource(
        source: CGImageSource, type: CFString, props: [CFString: Any], to output: URL, option: StripOption
    ) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(output as CFURL, type, 1, nil) else { return false }
        var changes: [CFString: Any] = [:]
        switch option {
        case .keepAll: return false
        case .removeLocation: changes[kCGImagePropertyGPSDictionary] = kCFNull
        case .removeAll:
            for key in originDictionaries { changes[key] = kCFNull }
            changes[kCGImagePropertyOrientation] = props[kCGImagePropertyOrientation]
        }
        CGImageDestinationAddImageFromSource(dest, source, 0, changes as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    /// Decodes the pixels and encodes a brand-new file with only the properties we keep.
    private static func reencode(
        source: CGImageSource, type: CFString, props: [CFString: Any], to output: URL, option: StripOption
    ) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(output as CFURL, type, 1, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return false }
        var newProps: [CFString: Any] = [:]
        switch option {
        case .keepAll:
            newProps = props
        case .removeLocation:
            newProps = props
            newProps[kCGImagePropertyGPSDictionary] = nil
        case .removeAll:
            newProps[kCGImagePropertyOrientation] = props[kCGImagePropertyOrientation]
        }
        newProps[kCGImageDestinationLossyCompressionQuality] = 0.95
        CGImageDestinationAddImage(dest, image, newProps as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    /// Re-reads a written file and checks that what should be gone is gone.
    static func isClean(_ url: URL, option: StripOption) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return false }

        let xmpTags: [CGImageMetadataTag] = {
            guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
                  let tags = CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag]
            else { return [] }
            return tags
        }()
        let tagNames = xmpTags.compactMap { CGImageMetadataTagCopyName($0) as String? }

        switch option {
        case .keepAll:
            return true
        case .removeLocation:
            return props[kCGImagePropertyGPSDictionary] == nil && !tagNames.contains { $0.hasPrefix("GPS") }
        case .removeAll:
            for key in originDictionaries where key != kCGImagePropertyExifDictionary && key != kCGImagePropertyTIFFDictionary {
                if props[key] != nil { return false }
            }
            for key in [kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary] {
                let dict = props[key] as? [String: Any] ?? [:]
                if !Set(dict.keys).isSubset(of: structuralTags) { return false }
            }
            return Set(tagNames).isSubset(of: structuralTags)
        }
    }

    // MARK: - Videos

    static func writeVideo(from input: URL, to output: URL, option: StripOption) async throws {
        let asset = AVURLAsset(url: input)

        // Metadata to carry over. An empty list on the export session means "copy the source's",
        // so the tracks are rebuilt in a composition (which has no metadata) and only these are added.
        let keep: [AVMetadataItem] = switch option {
        case .keepAll: try await asset.load(.metadata)
        case .removeLocation: try await asset.load(.metadata).filter { !MetadataReader.isLocation($0) }
        case .removeAll: []
        }

        let composition = AVMutableComposition()
        for track in try await asset.load(.tracks) {
            let (range, transform) = try await track.load(.timeRange, .preferredTransform)
            guard let copy = composition.addMutableTrack(
                withMediaType: track.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid
            ) else { continue }
            try copy.insertTimeRange(range, of: track, at: range.start)
            copy.preferredTransform = transform
        }

        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw MediaError.exportFailed("this video can't be exported")
        }
        if !keep.isEmpty { session.metadata = keep }

        let fileType: AVFileType = switch input.pathExtension.lowercased() {
        case "mp4": .mp4
        case "m4v": .m4v
        default: .mov
        }

        do {
            try await session.export(to: output, as: fileType)
        } catch {
            throw MediaError.exportFailed(error.localizedDescription)
        }
    }
}
