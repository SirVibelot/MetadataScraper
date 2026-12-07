import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@Suite struct MetadataTests {

    // MARK: Fixtures

    private func tempURL(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(name)
    }

    private func makeImage(type: UTType, name: String) throws -> URL {
        let url = try tempURL(name)
        let context = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        let image = context.makeImage()!

        let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        let props: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2024:05:01 10:20:30",
                kCGImagePropertyExifLensModel: "Test Lens",
            ],
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "TestCam",
                kCGImagePropertyTIFFModel: "Model X",
            ],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 37.33,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 122.03,
                kCGImagePropertyGPSLongitudeRef: "W",
            ],
        ]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    private func makeVideo() async throws -> URL {
        let url = try tempURL("clip.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)

        let location = AVMutableMetadataItem()
        location.identifier = .quickTimeMetadataLocationISO6709
        location.value = "+37.3300-122.0300/" as NSString
        location.dataType = kCMMetadataBaseDataType_UTF8 as String
        let make = AVMutableMetadataItem()
        make.identifier = .quickTimeMetadataMake
        make.value = "TestCam" as NSString
        make.dataType = kCMMetadataBaseDataType_UTF8 as String
        writer.metadata = [location, make]

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 48,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 48,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<10 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
        return url
    }

    private func props(_ url: URL) -> [CFString: Any] {
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
        return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
    }

    // MARK: Images

    @Test(arguments: [(UTType.jpeg, "photo.jpg"), (UTType.heic, "photo.heic"), (UTType.png, "photo.png")])
    func readsImageMetadata(type: UTType, name: String) async throws {
        let url = try makeImage(type: type, name: name)
        let item = try await MetadataReader.read(url: url, originalName: name)
        #expect(item.kind == .image)
        #expect(item.hasLocation)
        let titles = item.sections.map(\.title)
        #expect(titles.contains("Location (GPS)"))
        let gps = item.sections.first { $0.title == "Location (GPS)" }!
        #expect(gps.entries.first?.value == "37.330000, -122.030000")
        let json = try MetadataReader.jsonData(for: item)
        #expect(String(decoding: json, as: UTF8.self).contains("TestCam"))
    }

    @Test(arguments: [(UTType.jpeg, "photo.jpg"), (UTType.heic, "photo.heic"), (UTType.png, "photo.png")])
    func removesLocationOnly(type: UTType, name: String) async throws {
        let url = try makeImage(type: type, name: name)
        let item = try await MetadataReader.read(url: url, originalName: name)
        let out = try await MediaExporter.makeCopy(of: item, option: .removeLocation)
        #expect(out.lastPathComponent.contains("(no location)"))
        let p = props(out)
        #expect(p[kCGImagePropertyGPSDictionary] == nil)
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        #expect(tiff?[kCGImagePropertyTIFFMake] as? String == "TestCam")
        #expect(p[kCGImagePropertyOrientation] as? Int == 6)
    }

    @Test(arguments: [(UTType.jpeg, "photo.jpg"), (UTType.heic, "photo.heic"), (UTType.png, "photo.png")])
    func removesAllMetadata(type: UTType, name: String) async throws {
        let url = try makeImage(type: type, name: name)
        let item = try await MetadataReader.read(url: url, originalName: name)
        let out = try await MediaExporter.makeCopy(of: item, option: .removeAll)
        let p = props(out)
        #expect(p[kCGImagePropertyGPSDictionary] == nil)
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal] == nil)
        #expect(exif?[kCGImagePropertyExifLensModel] == nil)
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        #expect(tiff?[kCGImagePropertyTIFFMake] == nil)
        #expect(p[kCGImagePropertyOrientation] as? Int == 6)
        let reread = try await MetadataReader.read(url: out, originalName: out.lastPathComponent)
        #expect(!reread.hasLocation)
    }

    // MARK: Videos

    @Test func readsAndStripsVideo() async throws {
        let url = try await makeVideo()
        let item = try await MetadataReader.read(url: url, originalName: "clip.mov")
        #expect(item.kind == .video)
        #expect(item.hasLocation)
        #expect(item.sections.contains { $0.title == "Video Track" })

        let noLocation = try await MediaExporter.makeCopy(of: item, option: .removeLocation)
        let a = try await MetadataReader.read(url: noLocation, originalName: "a.mov")
        #expect(!a.hasLocation)
        let embedded = a.sections.first { $0.title == "Embedded Metadata" }
        #expect(embedded?.entries.contains { $0.value == "TestCam" } == true)

        let clean = try await MediaExporter.makeCopy(of: item, option: .removeAll)
        let b = try await MetadataReader.read(url: clean, originalName: "b.mov")
        #expect(!b.hasLocation)
        let leftover = b.sections.first { $0.title == "Embedded Metadata" }?.entries.map { "\($0.key)=\($0.value)" } ?? []
        #expect(leftover.isEmpty, "\(leftover)")
    }
}
