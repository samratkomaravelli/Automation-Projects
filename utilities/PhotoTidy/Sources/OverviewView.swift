import SwiftUI
import Charts

struct OverviewView: View {
    @EnvironmentObject var lib: Library
    @Binding var nav: Nav?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if lib.loading {
                    ProgressView("Reading your library…")
                } else {
                    stats
                    scanCard
                    savings
                    yearChart
                    note
                }
            }
            .padding(28)
            .frame(maxWidth: 1000, alignment: .leading)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Overview").font(.largeTitle.bold())
            Text("Your Mac's Photos library. To free space on the iPhone itself, use iPhone (cable) in the sidebar.")
                .foregroundStyle(.secondary)
        }
    }

    private var stats: some View {
        let photos = lib.items.filter(\.isPhoto).count
        let videos = lib.items.filter(\.isVideo).count
        return HStack(spacing: 14) {
            StatTile(label: "Items", value: lib.items.count.formatted())
            StatTile(label: "Photos", value: photos.formatted())
            StatTile(label: "Videos", value: videos.formatted())
            StatTile(label: "Total size",
                     value: lib.sizeProgress == nil ? fmtBytes(lib.totalBytes) : "Measuring…",
                     progress: lib.sizeProgress)
        }
    }

    private var scanCard: some View {
        GroupBox {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: "sparkle.magnifyingglass").font(.system(size: 30)).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Find duplicates and blurry photos").font(.headline)
                    if let p = lib.scanProgress {
                        ProgressView(value: p)
                        Text(lib.scanStatus).font(.caption).foregroundStyle(.secondary)
                    } else if let d = lib.lastScan {
                        Text("Last scanned \(d.formatted(.relative(presentation: .named))). Rescan after adding lots of new photos.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text("Looks at every photo on this Mac. Takes a while for a big library (roughly 10–20 minutes for 30,000 photos). You can keep using the app while it runs.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(lib.lastScan == nil ? "Start scan" : "Rescan") { Task { await lib.deepScan() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(lib.scanProgress != nil || lib.sizeProgress != nil)
            }
            .padding(8)
        }
    }

    private var savings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Where you could save space").font(.title2.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                ForEach(Category.allCases.filter { $0 != .largest }) { c in
                    let r = lib.reclaimable(c)
                    Button { nav = .cat(c) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(c.title, systemImage: c.icon).font(.headline)
                            if c.needsDeepScan && lib.lastScan == nil {
                                Text("Run the scan above").foregroundStyle(.secondary)
                            } else {
                                Text(fmtBytes(r.bytes)).font(.title.bold()).monospacedDigit()
                                Text("\(r.count.formatted()) items").foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
                        .padding(14)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Videos counts every video, so it's a ceiling, not a suggestion. Open it to pick the big ones you don't need.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var yearChart: some View {
        let data = lib.years.sorted().map { y -> (String, Double) in
            (String(y), Double(lib.items(year: y).reduce(0) { $0 + $1.bytes }) / 1_000_000_000)
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Space by year").font(.title2.bold())
            Chart(data, id: \.0) { row in
                BarMark(x: .value("Year", row.0), y: .value("GB", row.1))
                    .foregroundStyle(.tint)
            }
            .chartYAxisLabel("GB")
            .frame(height: 200)
            Text("Click a year in the sidebar to save it to an external drive and remove it from your library.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var note: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                Label("How deleting works", systemImage: "info.circle").font(.headline)
                Text("""
                Deleting here moves items to Recently Deleted in Photos on this Mac (and in iCloud, if this Mac uses iCloud Photos), where they stay for 30 days. \
                It reaches your iPhone only if the iPhone also has iCloud Photos turned on. If it doesn't, use iPhone (cable) to remove photos from the phone that are already on this Mac. \
                PhotoTidy remembers what you delete, so the iPhone screen can recognise those photos too.
                """)
                .font(.callout).foregroundStyle(.secondary)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct StatTile: View {
    let label: String, value: String
    var progress: Double? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.bold()).monospacedDigit()
            if let progress { ProgressView(value: progress).controlSize(.small) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }
}
