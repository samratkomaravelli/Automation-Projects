import SwiftUI

struct HomeView: View {
    @EnvironmentObject var lib: Library

    var body: some View {
        NavigationStack {
            List {
                summary
                scanSection
                Section("Free up space") {
                    ForEach(Category.allCases) { c in
                        NavigationLink(value: Route.category(c)) { CategoryRow(category: c) }
                    }
                }
                Section {
                    ForEach(lib.years, id: \.self) { y in
                        NavigationLink(value: Route.year(y)) {
                            let list = lib.items(year: y)
                            HStack {
                                Label(String(y), systemImage: "calendar")
                                Spacer()
                                Text("\(list.count.formatted()) · \(fmtBytes(list.reduce(0) { $0 + $1.bytes }))")
                                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("By year") } footer: {
                    Text("Open a year to review it, or select everything from that year at once.")
                }
                Section {
                    Toggle("Never suggest favourites", isOn: $lib.protectFavorites)
                } footer: {
                    Text("Deleted items go to Photos › Albums › Recently Deleted for 30 days. Delete them there to get the space back straight away.")
                }
            }
            .navigationTitle("PhotoTidy")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .category(.similar): SimilarView()
                case .category(let c): GridView(title: c.title, blurb: c.blurb, category: c, source: { lib.items(for: c) })
                case .year(let y):
                    GridView(title: String(y), blurb: "Everything from \(y).", category: nil, source: { lib.items(year: y) },
                             defaultSort: .oldest)
                }
            }
            .refreshable { await lib.reload() }
            .overlay { if lib.loading && lib.items.isEmpty { ProgressView("Reading your library…") } }
        }
    }

    private var summary: some View {
        Section {
            HStack(spacing: 10) {
                Stat(label: "Photos", value: lib.items.filter(\.isPhoto).count.formatted())
                Stat(label: "Videos", value: lib.items.filter(\.isVideo).count.formatted())
                Stat(label: "Size", value: lib.sizeProgress == nil ? fmtBytes(lib.totalBytes) : "…")
            }
            .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
            if let p = lib.sizeProgress {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: p)
                    Text("Measuring file sizes…").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var scanSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label("Find duplicates & blurry photos", systemImage: "sparkle.magnifyingglass").font(.headline)
                if let p = lib.scanProgress {
                    ProgressView(value: p)
                    Text(lib.scanStatus).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    Text("Keep PhotoTidy open. The screen stays on until it finishes.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(lib.lastScan.map { "Last scanned \($0.formatted(.relative(presentation: .named)))." }
                         ?? "Looks at every photo on this iPhone. A big library can take 10–20 minutes.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button(lib.lastScan == nil ? "Start scan" : "Scan again") { Task { await lib.scan() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(lib.sizeProgress != nil || lib.loading)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

private struct Stat: View {
    let label: String, value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CategoryRow: View {
    @EnvironmentObject var lib: Library
    let category: Category

    var body: some View {
        HStack {
            Label(category.title, systemImage: category.icon)
            Spacer()
            if category.needsScan && lib.lastScan == nil {
                Text("Scan first").font(.subheadline).foregroundStyle(.secondary)
            } else {
                let r = lib.reclaimable(category)
                if r.count == 0 {
                    Text("None").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(fmtBytes(r.bytes)).font(.subheadline.bold()).monospacedDigit()
                        Text("\(r.count.formatted()) items").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
