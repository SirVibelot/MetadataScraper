import PhotosUI
import SwiftUI

@main
struct MetadataScraperApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        #if os(macOS)
        .defaultSize(width: 720, height: 820)
        #endif
    }
}

struct ContentView: View {
    @State private var model = AppModel()
    @State private var showPhotoPicker = false
    @State private var showFileImporter = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var isDropTargeted = false

    var body: some View {
        NavigationStack {
            Group {
                if let item = model.item {
                    MetadataView(model: model, item: item)
                } else {
                    emptyState
                }
            }
            .navigationTitle("Metadata Scraper")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        openButtons
                    } label: {
                        Label("Open", systemImage: "plus")
                    }
                }
            }
        }
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $pickerItem,
            matching: .any(of: [.images, .videos]),
            preferredItemEncoding: .current
        )
        .onChange(of: pickerItem) { _, newValue in
            guard let newValue else { return }
            pickerItem = nil
            Task { await model.open(pickerItem: newValue) }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.image, .movie]) { result in
            switch result {
            case .success(let url): Task { await model.open(fileURL: url) }
            case .failure(let error): model.errorMessage = error.localizedDescription
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            Task { await model.open(fileURL: url) }
            return true
        } isTargeted: { isDropTargeted = $0 }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                    .background(Color.accentColor.opacity(0.08), in: .rect(cornerRadius: 12))
                    .overlay {
                        Label("Drop to read metadata", systemImage: "arrow.down.doc")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if model.isWorking {
                ProgressView()
                    .controlSize(.large)
                    .padding(24)
                    .background(.regularMaterial, in: .rect(cornerRadius: 12))
            }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        #if os(iOS)
        .sheet(item: $model.shareFile) { file in
            ActivityView(url: file.url)
        }
        #endif
    }

    @ViewBuilder
    private var openButtons: some View {
        Button("Choose from Photos…", systemImage: "photo.on.rectangle") { showPhotoPicker = true }
        #if os(macOS)
        Button("Choose File…", systemImage: "folder") { showFileImporter = true }
        #else
        Button("Choose from Files…", systemImage: "folder") { showFileImporter = true }
        #endif
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Image or Video", systemImage: "photo.badge.magnifyingglass")
        } description: {
            #if os(macOS)
            Text("Open a photo or video, or drag one onto this window, to see its metadata.")
            #else
            Text("Choose a photo or video to see its metadata.")
            #endif
        } actions: {
            VStack(spacing: 12) {
                openButtons
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

#if os(iOS)
/// The system share sheet: Save Image / Save Video, Save to Files, AirDrop…
struct ActivityView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
