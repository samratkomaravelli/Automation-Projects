import SwiftUI

struct SimilarView: View {
    @EnvironmentObject var lib: Library
    @State private var selected = Set<String>()
    @State private var preview: Item?
    @State private var shown = 60

    var body: some View {
        let groups = lib.similarGroups
        let extras = groups.reduce(Int64(0)) { $0 + $1.dropFirst().reduce(0) { $0 + $1.bytes } }
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Duplicates & similar").font(.largeTitle.bold())
                    Text("\(groups.count.formatted()) groups · \(fmtBytes(extras)) in extra copies").foregroundStyle(.secondary)
                }
                Text(Category.similar.blurb).foregroundStyle(.secondary)
                if lib.lastScan == nil {
                    ScanPrompt()
                } else {
                    HStack {
                        Text("Match")
                        Slider(value: $lib.similarThreshold, in: 0.05...0.6) {
                            EmptyView()
                        } minimumValueLabel: { Text("Near-identical").font(.caption) }
                          maximumValueLabel: { Text("Loosely similar").font(.caption) }
                            .frame(maxWidth: 420)
                    }
                }
            }
            .padding([.horizontal, .top], 20).padding(.bottom, 10)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(groups.prefix(shown).enumerated()), id: \.offset) { _, g in
                        GroupRow(group: g, selected: $selected, preview: $preview)
                    }
                    if groups.count > shown {
                        Button("Show more groups (\(groups.count - shown) left)") { shown += 60 }
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(20)
            }

            ActionBar(selected: $selected, visible: groups.flatMap { $0 },
                      extraLeading: AnyView(
                        Button("Select all extras") { selected = Set(groups.flatMap { $0.dropFirst().map(\.id) }) }
                            .buttonStyle(.borderedProminent)
                            .disabled(groups.isEmpty)))
        }
        .sheet(item: $preview) { PreviewView(item: $0) }
    }
}

private struct GroupRow: View {
    let group: [Item]
    @Binding var selected: Set<String>
    @Binding var preview: Item?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(group.first?.date?.formatted(date: .abbreviated, time: .shortened) ?? "")
                    .font(.headline)
                Text("\(group.count) items").foregroundStyle(.secondary)
                Spacer()
                Button("Select extras") { for it in group.dropFirst() { selected.insert(it.id) } }
                    .controlSize(.small)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Array(group.enumerated()), id: \.element.id) { i, it in
                        Thumb(item: it, selected: selected.contains(it.id), badge: i == 0 ? "Keep" : nil,
                              onPreview: { preview = it }, side: 150)
                            .frame(width: 150, height: 150)
                            .onTapGesture {
                                if selected.contains(it.id) { selected.remove(it.id) } else { selected.insert(it.id) }
                            }
                    }
                }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }
}
