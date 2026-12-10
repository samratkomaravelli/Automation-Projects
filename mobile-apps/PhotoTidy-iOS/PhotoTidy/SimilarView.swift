import SwiftUI

struct SimilarView: View {
    @EnvironmentObject var lib: Library
    @State private var selected = Set<String>()
    @State private var preview: Item?
    @State private var shown = 40

    var body: some View {
        let groups = lib.similarGroups
        let extraBytes = groups.reduce(Int64(0)) { $0 + lib.extras($1).reduce(0) { $0 + $1.bytes } }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Text(Category.similar.blurb).font(.subheadline).foregroundStyle(.secondary)
                if lib.lastScan == nil {
                    ScanPrompt()
                } else {
                    Text("\(groups.count.formatted()) groups · \(fmtBytes(extraBytes)) in extra copies")
                        .font(.subheadline.bold())
                    VStack(alignment: .leading, spacing: 2) {
                        Slider(value: $lib.similarThreshold, in: 0.05...0.6)
                        HStack { Text("Near-identical"); Spacer(); Text("Loosely similar") }
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                ForEach(Array(groups.prefix(shown).enumerated()), id: \.offset) { _, g in
                    GroupCard(group: g, selected: $selected, preview: $preview)
                }
                if groups.count > shown {
                    Button("Show more (\(groups.count - shown) left)") { shown += 40 }
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 12)
        }
        .navigationTitle("Duplicates & similar")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Select all extras") { selected = Set(groups.flatMap { lib.extras($0).map(\.id) }) }
                    Button("Select none") { selected.removeAll() }
                } label: { Image(systemName: "ellipsis.circle") }
                .disabled(groups.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom) { DeleteBar(selected: $selected) }
        .sheet(item: $preview) { PreviewSheet(item: $0) }
    }
}

private struct GroupCard: View {
    @EnvironmentObject var lib: Library
    let group: [Item]
    @Binding var selected: Set<String>
    @Binding var preview: Item?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(group.first?.date?.formatted(date: .abbreviated, time: .shortened) ?? "").font(.subheadline.bold())
                Text("\(group.count)").foregroundStyle(.secondary)
                Spacer()
                Button("Select extras") { for it in lib.extras(group) { selected.insert(it.id) } }
                    .font(.subheadline)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(group.enumerated()), id: \.element.id) { i, it in
                        Thumb(item: it, selected: selected.contains(it.id), badge: i == 0 ? "Keep" : nil)
                            .frame(width: 110, height: 110)
                            .onTapGesture {
                                if selected.contains(it.id) { selected.remove(it.id) } else { selected.insert(it.id) }
                            }
                            .contextMenu { Button { preview = it } label: { Label("Preview", systemImage: "eye") } }
                    }
                }
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }
}
