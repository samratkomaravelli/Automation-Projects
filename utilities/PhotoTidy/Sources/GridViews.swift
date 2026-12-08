import SwiftUI
import AVKit
import Photos

enum SortOrder: String, CaseIterable, Identifiable {
    case suggested = "Suggested", size = "Biggest first", date = "Oldest first", newest = "Newest first"
    var id: String { rawValue }
}

struct AssetGridView: View {
    @EnvironmentObject var lib: Library
    let title: String
    let blurb: String
    let source: () -> [Item]
    let category: Category?
    var defaultSort: SortOrder = .suggested

    @State private var selected = Set<String>()
    @State private var sort: SortOrder?
    @State private var preview: Item?

    private var list: [Item] {
        let base = source()
        switch sort ?? defaultSort {
        case .suggested: return base
        case .size: return base.sorted { $0.size > $1.size }
        case .date: return base.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        case .newest: return base.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        }
    }

    var body: some View {
        let items = list
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.largeTitle.bold())
                    Text("\(items.count.formatted()) items · \(fmtBytes(items.reduce(0) { $0 + $1.bytes }))")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("Sort", selection: Binding(get: { sort ?? defaultSort }, set: { sort = $0 })) {
                        ForEach(SortOrder.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .frame(width: 200)
                }
                Text(blurb).foregroundStyle(.secondary)
                if category == .blurry {
                    HStack {
                        Text("Strictness")
                        Slider(value: $lib.blurThreshold, in: 10...300) {
                            EmptyView()
                        } minimumValueLabel: { Text("Only very blurry").font(.caption) }
                          maximumValueLabel: { Text("Include soft").font(.caption) }
                            .frame(maxWidth: 420)
                    }
                }
                if category?.needsDeepScan == true && lib.lastScan == nil {
                    ScanPrompt()
                }
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 10)

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 8)], spacing: 8) {
                    ForEach(items) { it in
                        Thumb(item: it, selected: selected.contains(it.id),
                              caption: category == .blurry ? lib.blur[it.id].map { "sharpness \(Int($0))" } : nil,
                              onPreview: { preview = it })
                            .onTapGesture { toggle(it.id) }
                    }
                }
                .padding(20)
            }

            ActionBar(selected: $selected, visible: items)
        }
        .sheet(item: $preview) { PreviewView(item: $0) }
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }
}

struct ScanPrompt: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        HStack {
            if let p = lib.scanProgress {
                ProgressView(value: p).frame(maxWidth: 300)
                Text(lib.scanStatus).font(.callout).foregroundStyle(.secondary)
            } else {
                Text("Run the scan to fill this in.").foregroundStyle(.secondary)
                Button("Start scan") { Task { await lib.deepScan() } }
                    .disabled(lib.sizeProgress != nil)
            }
        }
    }
}

struct Thumb: View {
    let item: Item
    let selected: Bool
    var caption: String? = nil
    var badge: String? = nil
    var onPreview: () -> Void
    var side: CGFloat = 170

    @State private var image: NSImage?
    @State private var hover = false

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .clipped()
        .overlay(alignment: .bottom) {
            HStack(spacing: 4) {
                if item.isVideo { Image(systemName: "video.fill"); Text(fmtDuration(item.asset.duration)) }
                if item.asset.isFavorite { Image(systemName: "heart.fill") }
                Spacer()
                Text(item.size >= 0 ? fmtBytes(item.size) : "…")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
        }
        .overlay(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 3) {
                if let badge {
                    Text(badge).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.green, in: Capsule()).foregroundStyle(.white)
                }
                if let caption {
                    Text(caption).font(.caption2).padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.black.opacity(0.55), in: Capsule()).foregroundStyle(.white)
                }
            }
            .padding(6)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 4) {
                if hover {
                    Button(action: onPreview) {
                        Image(systemName: "eye.fill").padding(5).background(.black.opacity(0.55), in: Circle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.white).help("Preview")
                }
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Color.accentColor : .white)
                    .background(Circle().fill(selected ? .white : .black.opacity(0.3)).padding(2))
            }
            .padding(6)
        }
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 3))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .contextMenu { Button("Preview", action: onPreview) }
        .task(id: item.id) { image = await Thumbs.shared.image(for: item.asset, side: side * 2) }
    }
}

struct ActionBar: View {
    @EnvironmentObject var lib: Library
    @Binding var selected: Set<String>
    let visible: [Item]
    var extraLeading: AnyView? = nil

    @State private var confirmDelete = false
    @State private var albumSheet = false
    @State private var albumName = ""
    @State private var exportedIds: Set<String>?
    @State private var exportFailed = 0

    private var selectedBytes: Int64 { selected.compactMap { lib.item($0)?.bytes }.reduce(0, +) }

    var body: some View {
        HStack(spacing: 10) {
            if let extraLeading { extraLeading }
            Button("Select all") { selected = Set(visible.map(\.id)) }
            Button("Select none") { selected.removeAll() }.disabled(selected.isEmpty)
            Divider().frame(height: 18)
            Text(selected.isEmpty ? "Nothing selected" : "\(selected.count.formatted()) selected · \(fmtBytes(selectedBytes))")
                .monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            Button { albumSheet = true } label: { Label("Add to album…", systemImage: "rectangle.stack.badge.plus") }
                .disabled(selected.isEmpty)
            Button { exportThenOffer() } label: { Label("Save to folder…", systemImage: "externaldrive") }
                .disabled(selected.isEmpty)
                .help("Copy the originals to a folder or external drive, then choose whether to remove them from the library")
            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
                .disabled(selected.isEmpty)
                .keyboardShortcut(.delete, modifiers: .command)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.bar)
        .confirmationDialog("Delete \(selected.count.formatted()) items (\(fmtBytes(selectedBytes)))?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await doDelete(selected) } }
        } message: {
            Text("They move to Recently Deleted on this Mac and your iPhone, and you can get them back for 30 days. macOS will ask you to confirm too.")
        }
        .sheet(isPresented: $albumSheet) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Add \(selected.count) items to an album").font(.headline)
                TextField("Album name (new or existing)", text: $albumName).frame(width: 320)
                HStack {
                    Spacer()
                    Button("Cancel") { albumSheet = false }
                    Button("Add") {
                        let ids = selected, name = albumName
                        albumSheet = false
                        Task { await lib.addToAlbum(name, ids: ids); selected.removeAll() }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(albumName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(20)
        }
        .alert("Saved \(exportedIds?.count ?? 0) items", isPresented: Binding(get: { exportedIds != nil },
                                                                             set: { if !$0 { exportedIds = nil } })) {
            Button("Remove them from library", role: .destructive) {
                if let ids = exportedIds { Task { await doDelete(ids) } }
                exportedIds = nil
            }
            Button("Keep them", role: .cancel) { exportedIds = nil }
        } message: {
            Text(exportFailed > 0
                 ? "\(exportFailed) items couldn't be saved and will be left alone. Remove the saved ones from your library to free the space?"
                 : "Copies are safely in the folder. Remove them from your library to free the space?")
        }
    }

    private func doDelete(_ ids: Set<String>) async {
        if await lib.delete(ids) { selected.subtract(ids) }
    }

    private func exportThenOffer() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Save here"
        panel.message = "Choose a folder, ideally on an external drive. Items are saved into Year/Month folders."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let ids = Array(selected)
        Task {
            let ok = await lib.export(ids, to: url)
            exportFailed = ids.count - ok.count
            exportedIds = ok
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

struct PreviewView: View {
    let item: Item
    @Environment(\.dismiss) private var dismiss
    @State private var image: NSImage?
    @State private var player: AVPlayer?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if item.isVideo {
                    if let player { VideoPlayer(player: player) } else { ProgressView() }
                } else if let image {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    ProgressView()
                }
            }
            HStack {
                Text(item.date?.formatted(date: .long, time: .shortened) ?? "No date")
                Text("·")
                Text("\(item.asset.pixelWidth)×\(item.asset.pixelHeight)")
                Text("·")
                Text(fmtBytes(item.bytes))
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(minWidth: 900, minHeight: 650)
        .task {
            if item.isVideo {
                if let pi = await Thumbs.shared.playerItem(for: item.asset) { player = AVPlayer(playerItem: pi); player?.play() }
            } else {
                image = await Thumbs.shared.image(for: item.asset, side: 2000)
            }
        }
        .onDisappear { player?.pause() }
    }
}
