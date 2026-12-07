import SwiftUI

struct MetadataView: View {
    @Bindable var model: AppModel
    let item: MediaItem

    var body: some View {
        Form {
            Section {
                header
            }

            Section {
                Picker("When saving", selection: $model.stripOption) {
                    ForEach(StripOption.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                saveButtons
                if let status = model.statusMessage {
                    Label(status, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            } header: {
                Text("Save a Copy")
            } footer: {
                Text(saveFooter)
            }

            ForEach(item.sections) { section in
                Section(section.title) {
                    ForEach(section.entries) { entry in
                        LabeledContent(entry.key) {
                            Text(entry.value)
                                .multilineTextAlignment(.trailing)
                                .textSelection(.enabled)
                        }
                        .contextMenu {
                            Button("Copy Value", systemImage: "doc.on.doc") { copy(entry.value) }
                            Button("Copy “\(entry.key): …”", systemImage: "doc.on.doc") {
                                copy("\(entry.key): \(entry.value)")
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            Group {
                if let thumbnail = model.thumbnail {
                    Image(decorative: thumbnail, scale: 1)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: item.kind == .video ? "film" : "photo")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 96, height: 96)
            .background(.quaternary)
            .clipShape(.rect(cornerRadius: 10))
            #if os(macOS)
            .onDrag { model.dragProvider() }
            .help("Drag to Finder to save a copy")
            #endif

            VStack(alignment: .leading, spacing: 6) {
                Text(item.originalName)
                    .font(.headline)
                    .lineLimit(2)
                Text(item.kind == .video ? "Video" : "Image")
                    .foregroundStyle(.secondary)
                if item.hasLocation {
                    Label("Contains location", systemImage: "location.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var saveButtons: some View {
        #if os(iOS)
        Button("Save to Photos", systemImage: "square.and.arrow.down") {
            Task { await model.saveToPhotos() }
        }
        Button("Share or Save to Files…", systemImage: "square.and.arrow.up") {
            Task { await model.shareCopy() }
        }
        Button("Export Metadata as JSON…", systemImage: "curlybraces") {
            Task { await model.shareJSON() }
        }
        #else
        HStack {
            Button("Save Copy As…", systemImage: "square.and.arrow.down") {
                Task { await model.saveCopyAs() }
            }
            .buttonStyle(.borderedProminent)
            Button("Export Metadata as JSON…", systemImage: "curlybraces") {
                Task { await model.saveJSONAs() }
            }
        }
        #endif
    }

    private var saveFooter: String {
        let summary = switch model.stripOption {
        case .keepAll: "The copy keeps all of the metadata below."
        case .removeLocation: "The copy keeps everything except GPS location."
        case .removeAll: "The copy has its EXIF, GPS, camera and other embedded metadata removed."
        }
        #if os(macOS)
        return summary + " You can also drag the thumbnail into Finder to save a copy."
        #else
        return summary
        #endif
    }

    private func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
