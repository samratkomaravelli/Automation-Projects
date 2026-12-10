import SwiftUI
import AVKit

enum SortOrder: String, CaseIterable, Identifiable {
    case suggested = "Suggested", biggest = "Biggest first", oldest = "Oldest first", newest = "Newest first"
    var id: String { rawValue }
}

struct GridView: View {
    @EnvironmentObject var lib: Library
    let title: String
    let blurb: String
    let category: Category?
    let source: () -> [Item]
    var defaultSort: SortOrder = .suggested

    @State private var selected = Set<String>()
    @State private var sort: SortOrder?
    @State private var preview: Item?

    private var list: [Item] {
        let base = source()
        switch sort ?? defaultSort {
        case .suggested: return base
        case .biggest: return base.sorted { $0.size > $1.size }
        case .oldest: return base.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        case .newest: return base.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        }
    }

    var body: some View {
        let items = list
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(blurb).font(.subheadline).foregroundStyle(.secondary)
                Text("\(items.count.formatted()) items · \(fmtBytes(items.reduce(0) { $0 + $1.bytes }))")
                    .font(.subheadline.bold())
                if category == .blurry {
                    VStack(alignment: .leading, spacing: 2) {
                        Slider(value: $lib.blurThreshold, in: 10...300)
                        HStack { Text("Only very blurry"); Spacer(); Text("Include soft") }
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if category?.needsScan == true && lib.lastScan == nil {
                    ScanPrompt()
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 3)], spacing: 3) {
                    ForEach(items) { it in
                        Thumb(item: it, selected: selected.contains(it.id),
                              caption: category == .blurry ? lib.blur[it.id].map { "sharp \(Int($0))" } : nil)
                            .onTapGesture { toggle(it.id) }
                            .contextMenu {
                                Button { preview = it } label: { Label("Preview", systemImage: "eye") }
                            }
                    }
                }
            }
            .padding(.horizontal, 12)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort", selection: Binding(get: { sort ?? defaultSort }, set: { sort = $0 })) {
                        ForEach(SortOrder.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Divider()
                    Button("Select all") { selected = Set(items.map(\.id)) }
                    Button("Select none") { selected.removeAll() }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .safeAreaInset(edge: .bottom) { DeleteBar(selected: $selected) }
        .sheet(item: $preview) { PreviewSheet(item: $0) }
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }
}

struct ScanPrompt: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let p = lib.scanProgress {
                ProgressView(value: p)
                Text(lib.scanStatus).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            } else {
                Text("Run the scan to fill this in.").foregroundStyle(.secondary)
                Button("Start scan") { Task { await lib.scan() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(lib.sizeProgress != nil)
            }
        }
        .padding(.vertical, 4)
    }
}

struct DeleteBar: View {
    @EnvironmentObject var lib: Library
    @Binding var selected: Set<String>
    @State private var working = false

    var body: some View {
        let bytes = selected.compactMap { lib.item($0)?.bytes }.reduce(0, +)
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(selected.isEmpty ? "Tap photos to select" : "\(selected.count.formatted()) selected")
                    .font(.subheadline.bold())
                if !selected.isEmpty {
                    Text(fmtBytes(bytes)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !selected.isEmpty {
                Button("Clear") { selected.removeAll() }
            }
            Button(role: .destructive) {
                working = true
                let ids = selected
                Task {
                    if await lib.delete(ids) { selected.subtract(ids) }
                    working = false
                }
            } label: {
                if working { ProgressView() } else { Label("Delete", systemImage: "trash") }
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(selected.isEmpty || working)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }
}

struct Thumb: View {
    let item: Item
    let selected: Bool
    var caption: String? = nil
    var badge: String? = nil
    @State private var image: UIImage?

    var body: some View {
        Color.secondary.opacity(0.15)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipped()
            .overlay(alignment: .bottom) {
                HStack(spacing: 3) {
                    if item.isVideo { Image(systemName: "video.fill"); Text(fmtDuration(item.asset.duration)) }
                    if item.isFavorite { Image(systemName: "heart.fill") }
                    Spacer(minLength: 0)
                    Text(item.size >= 0 ? fmtBytes(item.size) : "…")
                }
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 4).padding(.vertical, 3)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
            }
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    if let badge {
                        Text(badge).font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.green, in: Capsule()).foregroundStyle(.white)
                    }
                    if let caption {
                        Text(caption).font(.system(size: 9))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(.black.opacity(0.55), in: Capsule()).foregroundStyle(.white)
                    }
                }
                .padding(4)
            }
            .overlay(alignment: .topTrailing) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(selected ? Color.accentColor : .white)
                    .background(Circle().fill(selected ? .white : .black.opacity(0.25)).padding(2))
                    .padding(4)
            }
            .overlay { if selected { Color.white.opacity(0.18) } }
            .contentShape(Rectangle())
            .task(id: item.id) { image = await Thumbs.shared.image(for: item.asset, side: 240) }
    }
}

struct PreviewSheet: View {
    let item: Item
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var player: AVPlayer?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if item.isVideo {
                    if let player { VideoPlayer(player: player) } else { ProgressView().tint(.white) }
                } else if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    ProgressView().tint(.white)
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(item.date?.formatted(date: .abbreviated, time: .shortened) ?? "No date").font(.subheadline.bold())
                        Text(fmtBytes(item.bytes)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            if item.isVideo {
                if let pi = await Thumbs.shared.playerItem(for: item.asset) { player = AVPlayer(playerItem: pi); player?.play() }
            } else {
                image = await Thumbs.shared.image(for: item.asset, side: 1600)
            }
        }
        .onDisappear { player?.pause() }
    }
}
