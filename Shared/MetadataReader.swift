import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Reads metadata out of image and video files.
enum MetadataReader {

    static func contentType(for url: URL) -> UTType? {
        if let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType { return type }
        return UTType(filenameExtension: url.pathExtension)
    }

    static func kind(for type: UTType) -> MediaKind? {
        if type.conforms(to: .movie) || type.conforms(to: .audiovisualContent) { return .video }
        if type.conforms(to: .image) { return .image }
        return nil
    }

    static func read(url: URL, originalName: String) async throws -> MediaItem {
        guard let type = contentType(for: url), let kind = kind(for: type) else {
            throw MediaError.unsupportedFile
        }

        var sections = [fileSection(url: url, name: originalName, type: type)]
        let hasLocation: Bool
        switch kind {
        case .image:
            let (imageSections, location) = try readImage(url: url)
            sections += imageSections
            hasLocation = location
        case .video:
            let (videoSections, location) = try await readVideo(url: url)
            sections += videoSections
            hasLocation = location
        }

        return MediaItem(
            url: url,
            originalName: originalName,
            kind: kind,
            contentType: type,
            sections: sections.filter { !$0.entries.isEmpty },
            hasLocation: hasLocation
        )
    }

    // MARK: - File

    private static func fileSection(url: URL, name: String, type: UTType) -> MetadataSection {
        var entries = [
            MetadataEntry(key: "Name", value: name),
            MetadataEntry(key: "Type", value: type.localizedDescription ?? type.identifier),
        ]
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            entries.append(MetadataEntry(key: "Size", value: ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)))
        }
        return MetadataSection(title: "File", entries: entries)
    }

    // MARK: - Images

    /// Known ImageIO dictionaries, in display order, with friendly titles.
    private static let imageDictionaryTitles: [(key: CFString, title: String)] = [
        (kCGImagePropertyExifDictionary, "EXIF"),
        (kCGImagePropertyGPSDictionary, "Location (GPS)"),
        (kCGImagePropertyTIFFDictionary, "Camera (TIFF)"),
        (kCGImagePropertyIPTCDictionary, "IPTC"),
        (kCGImagePropertyExifAuxDictionary, "EXIF Aux"),
        (kCGImagePropertyMakerAppleDictionary, "Apple Maker Notes"),
    ]

    static func readImage(url: URL) throws -> ([MetadataSection], hasLocation: Bool) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        else { throw MediaError.unreadable }

        var sections: [MetadataSection] = []

        // Top-level scalar values: dimensions, colour model, orientation…
        let general = props
            .filter { !($0.value is [String: Any]) }
            .sorted { $0.key < $1.key }
            .map { MetadataEntry(key: prettyKey($0.key), value: format($0.value)) }
        sections.append(MetadataSection(title: "Image", entries: general))

        var handled = Set<String>()
        for (key, title) in imageDictionaryTitles {
            let key = key as String
            guard let dict = props[key] as? [String: Any] else { continue }
            handled.insert(key)
            var entries = dictEntries(dict)
            if key == kCGImagePropertyGPSDictionary as String, let coords = coordinates(fromGPS: dict) {
                entries.insert(MetadataEntry(key: "Coordinates", value: coords), at: 0)
            }
            sections.append(MetadataSection(title: title, entries: entries))
        }

        // Any other dictionaries ({JFIF}, {PNG}, {HEIF}, other maker notes…)
        for (key, value) in props.sorted(by: { $0.key < $1.key }) where !handled.contains(key) {
            guard let dict = value as? [String: Any] else { continue }
            let title = key.trimmingCharacters(in: CharacterSet(charactersIn: "{}"))
            sections.append(MetadataSection(title: title, entries: dictEntries(dict)))
        }

        let hasLocation = props[kCGImagePropertyGPSDictionary as String] != nil
        return (sections, hasLocation)
    }

    private static func dictEntries(_ dict: [String: Any]) -> [MetadataEntry] {
        dict.sorted { $0.key < $1.key }
            .map { MetadataEntry(key: prettyKey($0.key), value: format($0.value)) }
    }

    private static func coordinates(fromGPS gps: [String: Any]) -> String? {
        guard let lat = gps[kCGImagePropertyGPSLatitude as String] as? Double,
              let lon = gps[kCGImagePropertyGPSLongitude as String] as? Double
        else { return nil }
        let latRef = gps[kCGImagePropertyGPSLatitudeRef as String] as? String ?? "N"
        let lonRef = gps[kCGImagePropertyGPSLongitudeRef as String] as? String ?? "E"
        let signedLat = latRef == "S" ? -lat : lat
        let signedLon = lonRef == "W" ? -lon : lon
        return String(format: "%.6f, %.6f", signedLat, signedLon)
    }

    // MARK: - Videos

    static func readVideo(url: URL) async throws -> ([MetadataSection], hasLocation: Bool) {
        let asset = AVURLAsset(url: url)
        let (duration, metadata, tracks) = try await asset.load(.duration, .metadata, .tracks)

        var sections: [MetadataSection] = []

        // General
        var general: [MetadataEntry] = []
        if duration.isNumeric {
            let seconds = duration.seconds
            general.append(MetadataEntry(key: "Duration", value: Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 1, fractionalSecondsLength: 2)))))
        }
        if let created = try? await asset.load(.creationDate),
           let date = try? await created.load(.dateValue) {
            general.append(MetadataEntry(key: "Created", value: date.formatted(date: .abbreviated, time: .standard)))
        }
        sections.append(MetadataSection(title: "Video", entries: general))

        // Tracks
        for track in tracks {
            let entries = await trackEntries(track)
            let title: String = switch track.mediaType {
            case .video: "Video Track"
            case .audio: "Audio Track"
            default: "\(track.mediaType.rawValue.capitalized) Track"
            }
            sections.append(MetadataSection(title: title, entries: entries))
        }

        // Embedded metadata (QuickTime, iTunes, ID3…)
        var metaEntries: [MetadataEntry] = []
        var hasLocation = false
        for item in metadata {
            if isLocation(item) { hasLocation = true }
            guard let value = await stringValue(of: item) else { continue }
            metaEntries.append(MetadataEntry(key: metadataKeyName(item), value: value))
        }
        sections.append(MetadataSection(title: "Embedded Metadata", entries: metaEntries))

        return (sections, hasLocation)
    }

    static func isLocation(_ item: AVMetadataItem) -> Bool {
        item.commonKey == .commonKeyLocation
            || item.identifier == .quickTimeMetadataLocationISO6709
            || item.identifier == .quickTimeUserDataLocationISO6709
            || (item.identifier?.rawValue.localizedCaseInsensitiveContains("location") ?? false)
    }

    private static func trackEntries(_ track: AVAssetTrack) async -> [MetadataEntry] {
        var entries: [MetadataEntry] = []
        guard let (formats, rate, size, transform, fps) = try? await track.load(
            .formatDescriptions, .estimatedDataRate, .naturalSize, .preferredTransform, .nominalFrameRate
        ) else { return entries }

        if let format = formats.first {
            entries.append(MetadataEntry(key: "Codec", value: fourCC(CMFormatDescriptionGetMediaSubType(format))))
            if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
                entries.append(MetadataEntry(key: "Sample Rate", value: "\(Int(asbd.mSampleRate)) Hz"))
                entries.append(MetadataEntry(key: "Channels", value: "\(asbd.mChannelsPerFrame)"))
            }
        }
        if track.mediaType == .video {
            let rotated = size.applying(transform)
            entries.append(MetadataEntry(key: "Resolution", value: "\(Int(abs(rotated.width))) × \(Int(abs(rotated.height)))"))
            if fps > 0 { entries.append(MetadataEntry(key: "Frame Rate", value: String(format: "%.2f fps", fps))) }
        }
        if rate > 0 {
            entries.append(MetadataEntry(key: "Bit Rate", value: String(format: "%.0f kbps", rate / 1000)))
        }
        return entries
    }

    private static func stringValue(of item: AVMetadataItem) async -> String? {
        if let date = try? await item.load(.dateValue) {
            return date.formatted(date: .abbreviated, time: .standard)
        }
        if let string = try? await item.load(.stringValue) { return string }
        if let number = try? await item.load(.numberValue) { return number.stringValue }
        if let data = try? await item.load(.dataValue) { return "\(data.count) bytes of data" }
        return nil
    }

    private static func metadataKeyName(_ item: AVMetadataItem) -> String {
        if let common = item.commonKey?.rawValue { return prettyKey(common) }
        guard var raw = item.identifier?.rawValue ?? (item.key as? String) else { return "Unknown" }
        // "mdta/com.apple.quicktime.make" -> "make"
        if let slash = raw.firstIndex(of: "/") { raw = String(raw[raw.index(after: slash)...]) }
        for prefix in ["com.apple.quicktime.", "com.apple."] where raw.hasPrefix(prefix) {
            raw = String(raw.dropFirst(prefix.count))
        }
        return prettyKey(raw)
    }

    // MARK: - Formatting

    static func format(_ value: Any) -> String {
        switch value {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        case let a as [Any]: return a.map(format).joined(separator: ", ")
        case let d as [String: Any]:
            return d.sorted { $0.key < $1.key }.map { "\($0.key): \(format($0.value))" }.joined(separator: "; ")
        case let data as Data: return "\(data.count) bytes of data"
        default: return String(describing: value)
        }
    }

    /// "DateTimeOriginal" -> "Date Time Original", "location.ISO6709" -> "Location ISO6709"
    static func prettyKey(_ key: String) -> String {
        let cleaned = key.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "_", with: " ")
        var result = ""
        var previous: Character?
        for char in cleaned {
            if let previous, char.isUppercase, previous.isLowercase {
                result.append(" ")
            }
            result.append(char)
            previous = char
        }
        guard let first = result.first else { return key }
        return first.uppercased() + result.dropFirst()
    }

    private static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        let string = String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? ""
        return string.isEmpty ? "\(code)" : string
    }

    // MARK: - Thumbnails

    static func thumbnail(for item: MediaItem, maxPixelSize: Int = 800) async -> CGImage? {
        switch item.kind {
        case .image:
            guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        case .video:
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: item.url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
            return try? await generator.image(at: .zero).image
        }
    }

    // MARK: - JSON

    static func jsonData(for item: MediaItem) throws -> Data {
        var root: [String: [String: String]] = [:]
        for section in item.sections {
            var dict: [String: String] = [:]
            for entry in section.entries { dict[entry.key] = entry.value }
            root[section.title] = dict
        }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }
}
