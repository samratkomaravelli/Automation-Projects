import UIKit
import Photos
import Vision

@MainActor
final class Library: ObservableObject {
    @Published var authorized = false
    @Published var denied = false
    @Published var loading = false
    @Published private(set) var items: [Item] = []
    @Published var sizeProgress: Double?
    @Published var scanProgress: Double?
    @Published var scanStatus = ""
    @Published private(set) var blur: [String: Float] = [:]
    @Published private(set) var lastScan: Date?
    @Published private(set) var similarGroups: [[Item]] = []
    @Published var errorMessage: String?

    @Published var similarThreshold: Double = 0.30 { didSet { recomputeGroups() } }
    @Published var blurThreshold: Double = 60
    /// Favourites (hearted photos) are never suggested for deleting.
    @Published var protectFavorites = UserDefaults.standard.object(forKey: "protectFavorites") as? Bool ?? true {
        didSet { UserDefaults.standard.set(protectFavorites, forKey: "protectFavorites"); recomputeGroups() }
    }

    private var pairs: [Pair] = []
    private var index: [String: Int] = [:]
    private let window: TimeInterval = 120   // seconds apart for two photos to be compared

    // MARK: Loading

    func start() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        authorized = status == .authorized || status == .limited
        denied = !authorized
        if authorized { await reload() }
    }

    func reload() async {
        loading = true
        let cache = Cache.load()
        let loaded: [Item] = await Task.detached(priority: .userInitiated) {
            let opts = PHFetchOptions()
            opts.includeAllBurstAssets = true
            opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
            let r = PHAsset.fetchAssets(with: opts)
            var out: [Item] = []
            out.reserveCapacity(r.count)
            r.enumerateObjects { a, _, _ in out.append(Item(asset: a, size: cache.sizes[a.localIdentifier] ?? -1)) }
            return out
        }.value
        items = loaded
        rebuildIndex()
        blur = cache.blur.filter { index[$0.key] != nil }
        pairs = cache.pairs.filter { index[$0.a] != nil && index[$0.b] != nil }
        lastScan = cache.lastScan
        recomputeGroups()
        loading = false
        await measureSizes()
    }

    private func rebuildIndex() {
        index = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($1.id, $0) })
    }

    private func measureSizes() async {
        let missing = items.filter { $0.size < 0 }.map(\.asset)
        guard !missing.isEmpty else { return }
        sizeProgress = 0
        var done = 0
        for chunk in missing.chunked(400) {
            let res: [(String, Int64)] = await Task.detached(priority: .utility) {
                chunk.map { ($0.localIdentifier, Analyzer.fileSize(of: $0)) }
            }.value
            for (id, s) in res { if let i = index[id] { items[i].size = s } }
            done += chunk.count
            sizeProgress = Double(done) / Double(missing.count)
        }
        sizeProgress = nil
        addVideoDuplicatePairs()
        saveCache()
    }

    func saveCache() {
        var c = Cache()
        for it in items where it.size >= 0 { c.sizes[it.id] = it.size }
        c.blur = blur
        c.pairs = pairs
        c.lastScan = lastScan
        Task.detached(priority: .background) { c.save() }
    }

    // MARK: Lookups

    func item(_ id: String) -> Item? { index[id].map { items[$0] } }
    var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    var years: [Int] { Array(Set(items.compactMap(\.year))).sorted(by: >) }

    private func suggestable(_ it: Item) -> Bool { !(protectFavorites && it.isFavorite) }

    func items(for cat: Category) -> [Item] {
        switch cat {
        case .largest:
            return Array(items.filter { $0.size > 0 && suggestable($0) }.sorted { $0.size > $1.size }.prefix(1000))
        case .videos:
            return items.filter { $0.isVideo && suggestable($0) }.sorted { $0.size > $1.size }
        case .screenshots:
            return items.filter { $0.isScreenshot && suggestable($0) }
        case .screenRecordings:
            return items.filter { $0.isScreenRecording && suggestable($0) }.sorted { $0.size > $1.size }
        case .bursts:
            return items.filter { $0.isBurstExtra && suggestable($0) }
        case .blurry:
            let t = Float(blurThreshold)
            return items.filter { $0.isPhoto && !$0.isScreenshot && suggestable($0) && (blur[$0.id] ?? .infinity) < t }
                .sorted { (blur[$0.id] ?? 0) < (blur[$1.id] ?? 0) }
        case .similar:
            return similarGroups.flatMap { $0.dropFirst() }
        }
    }

    func items(year: Int) -> [Item] { items.filter { $0.year == year } }

    func reclaimable(_ cat: Category) -> (count: Int, bytes: Int64) {
        let list = items(for: cat)
        return (list.count, list.reduce(0) { $0 + $1.bytes })
    }

    // MARK: Similar groups

    private func keepRank(_ a: Item, _ b: Item) -> Bool {
        if a.isFavorite != b.isFavorite { return a.isFavorite }
        if a.isBurstExtra != b.isBurstExtra { return !a.isBurstExtra }
        let pa = a.pixels / 1_000_000, pb = b.pixels / 1_000_000
        if pa != pb { return pa > pb }
        let ba = blur[a.id] ?? 0, bb = blur[b.id] ?? 0
        if abs(ba - bb) > 20 { return ba > bb }
        return a.size > b.size
    }

    private func recomputeGroups() {
        let t = Float(similarThreshold)
        var parent: [String: String] = [:]
        func find(_ x: String) -> String {
            var r = x
            while let p = parent[r], p != r { r = p }
            var c = x
            while let p = parent[c], p != r { parent[c] = r; c = p }
            return r
        }
        for p in pairs where p.d <= t {
            if parent[p.a] == nil { parent[p.a] = p.a }
            if parent[p.b] == nil { parent[p.b] = p.b }
            let ra = find(p.a), rb = find(p.b)
            if ra != rb { parent[ra] = rb }
        }
        var groups: [String: [Item]] = [:]
        for id in parent.keys { if let it = item(id) { groups[find(id), default: []].append(it) } }
        similarGroups = groups.values
            .filter { $0.count > 1 }
            .map { g in
                let sorted = g.sorted(by: keepRank)
                // Protected favourites are never extras: keep them at the front.
                return protectFavorites ? sorted.filter(\.isFavorite) + sorted.filter { !$0.isFavorite } : sorted
            }
            .filter { g in g.dropFirst().contains { suggestable($0) } }
            .sorted { ($0.first?.date ?? .distantPast) > ($1.first?.date ?? .distantPast) }
    }

    /// Extras in a group that may be suggested (never protected favourites).
    func extras(_ group: [Item]) -> [Item] { group.dropFirst().filter(suggestable) }

    private func addVideoDuplicatePairs() {
        pairs.removeAll { $0.d < 0 }
        var buckets: [String: [String]] = [:]
        for v in items where v.isVideo && v.size > 0 {
            buckets["\(v.size)|\(Int(v.asset.duration.rounded()))", default: []].append(v.id)
        }
        for ids in buckets.values where ids.count > 1 {
            for i in 1..<ids.count { pairs.append(Pair(a: ids[0], b: ids[i], d: -1)) }
        }
        recomputeGroups()
    }

    // MARK: Scan for duplicates and blurry photos

    func scan() async {
        guard scanProgress == nil else { return }
        UIApplication.shared.isIdleTimerDisabled = true   // keep the screen on while scanning
        defer { UIApplication.shared.isIdleTimerDisabled = false }

        let photos = items.filter { $0.isPhoto && !$0.isScreenshot }
        let assets = photos.map(\.asset)
        let dates = photos.map { $0.date?.timeIntervalSince1970 }
        var wantFP = [Bool](repeating: false, count: photos.count)
        for i in 0..<photos.count {
            guard let di = dates[i] else { continue }
            var j = i + 1
            while j < photos.count, let dj = dates[j], dj - di <= window {
                wantFP[i] = true; wantFP[j] = true; j += 1
            }
        }
        let wantPrint = wantFP

        scanProgress = 0
        scanStatus = "Looking at \(photos.count.formatted()) photos…"
        var sharp = [Float?](repeating: nil, count: photos.count)
        var prints = [VNFeaturePrintObservation?](repeating: nil, count: photos.count)
        var hashes = [UInt64?](repeating: nil, count: photos.count)
        let started = Date()
        var start = 0
        while start < photos.count {
            let end = min(start + 200, photos.count)
            let range = Array(start..<end)
            let res: [(Int, Float?, VNFeaturePrintObservation?, UInt64?)] = await Task.detached(priority: .userInitiated) {
                let box = ResultBox()
                DispatchQueue.concurrentPerform(iterations: range.count) { k in
                    let i = range[k]
                    guard let cg = Analyzer.thumbnail(assets[i]) else { return }
                    let s = Analyzer.sharpness(cg)
                    let f = wantPrint[i] ? Analyzer.featurePrint(cg) : nil
                    let hsh = wantPrint[i] ? Analyzer.dHash(cg) : nil
                    box.add((i, s, f, hsh))
                }
                return box.items
            }.value
            for (i, s, f, hsh) in res { sharp[i] = s; prints[i] = f; hashes[i] = hsh }
            start = end
            scanProgress = Double(start) / Double(photos.count) * 0.95
            let elapsed = Date().timeIntervalSince(started)
            let left = elapsed / Double(start) * Double(photos.count - start)
            scanStatus = "\(start.formatted()) of \(photos.count.formatted()) photos · \(timeLeft(left))"
        }

        scanStatus = "Comparing neighbours…"
        let ids = photos.map(\.id)
        let allPrints = prints
        let allHashes = hashes
        let win = window
        let found: [Pair] = await Task.detached(priority: .userInitiated) {
            var out: [Pair] = []
            for i in 0..<ids.count {
                guard let di = dates[i] else { continue }
                var j = i + 1
                while j < ids.count, let dj = dates[j], dj - di <= win {
                    var d: Float = 9
                    if let fi = allPrints[i], let fj = allPrints[j] {
                        if (try? fi.computeDistance(&d, to: fj)) == nil { d = 9 }
                    } else if let hi = allHashes[i], let hj = allHashes[j] {
                        // Fallback without Vision: only near-exact copies (≤ 6 of 64 bits differ).
                        let bits = (hi ^ hj).nonzeroBitCount
                        if bits <= 6 { d = Float(bits) / 40 }
                    }
                    if d < 0.7 { out.append(Pair(a: ids[i], b: ids[j], d: d)) }
                    j += 1
                }
            }
            return out
        }.value

        var newBlur: [String: Float] = [:]
        for (i, s) in sharp.enumerated() { if let s { newBlur[ids[i]] = s } }
        blur = newBlur
        pairs = found
        addVideoDuplicatePairs()
        lastScan = Date()
        scanProgress = nil
        scanStatus = ""
        saveCache()
    }

    private func timeLeft(_ s: TimeInterval) -> String {
        if !s.isFinite { return "estimating…" }
        if s < 60 { return "under a minute left" }
        return "about \(Int((s / 60).rounded())) min left"
    }

    // MARK: Delete

    /// One system confirmation for the whole selection; items move to Recently Deleted.
    func delete(_ ids: Set<String>) async -> Bool {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(ids), options: nil)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets)
            }
        } catch {
            let ns = error as NSError
            if !(ns.domain == "PHPhotosErrorDomain" && ns.code == 3072) {   // 3072 = you tapped Don't Allow
                errorMessage = "Couldn't delete: \(error.localizedDescription)"
            }
            return false
        }
        items.removeAll { ids.contains($0.id) }
        rebuildIndex()
        pairs.removeAll { ids.contains($0.a) || ids.contains($0.b) }
        for id in ids { blur[id] = nil }
        recomputeGroups()
        saveCache()
        return true
    }
}

private final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var items: [(Int, Float?, VNFeaturePrintObservation?, UInt64?)] = []
    func add(_ x: (Int, Float?, VNFeaturePrintObservation?, UInt64?)) { lock.lock(); items.append(x); lock.unlock() }
}
