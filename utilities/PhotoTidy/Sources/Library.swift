import AppKit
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
    @Published var busy: String?           // message for long-running actions
    @Published var busyProgress: Double?
    @Published var errorMessage: String?

    @Published var similarThreshold: Double = 0.30 { didSet { recomputeGroups() } }
    @Published var blurThreshold: Double = 60

    @Published private(set) var deletedLog = DeletedLog.load()
    private var pairs: [Pair] = []
    private var index: [String: Int] = [:]

    /// Seconds between two photos for them to be compared as possible duplicates.
    private let window: TimeInterval = 120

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
            r.enumerateObjects { a, _, _ in
                let id = a.localIdentifier
                out.append(Item(asset: a, size: cache.sizes[id] ?? -1, filename: cache.names[id]))
            }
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
        let missing = items.filter { $0.size < 0 || $0.filename == nil }.map(\.asset)
        guard !missing.isEmpty else { return }
        sizeProgress = 0
        var done = 0
        for chunk in missing.chunked(400) {
            let res: [(String, Int64, String?)] = await Task.detached(priority: .utility) {
                chunk.map { a in let (s, n) = Analyzer.sizeAndName(of: a); return (a.localIdentifier, s, n) }
            }.value
            for (id, s, n) in res {
                if let i = index[id] { items[i].size = s; items[i].filename = n ?? "" }
            }
            done += chunk.count
            sizeProgress = Double(done) / Double(missing.count)
        }
        sizeProgress = nil
        addVideoDuplicatePairs()
        saveCache()
    }

    func saveCache() {
        var c = Cache()
        for it in items {
            if it.size >= 0 { c.sizes[it.id] = it.size }
            if let n = it.filename { c.names[it.id] = n }
        }
        c.blur = blur
        c.pairs = pairs
        c.lastScan = lastScan
        Task.detached(priority: .background) { c.save() }
    }

    // MARK: Lookups

    func item(_ id: String) -> Item? { index[id].map { items[$0] } }

    /// True once every item's filename is known (needed to match iPhone photos).
    var namesReady: Bool { sizeProgress == nil && !loading }

    /// stem -> Mac items with that filename stem, for matching iPhone photos.
    func stemIndex() -> [String: [Item]] {
        var out: [String: [Item]] = [:]
        for it in items { if let n = it.filename, !n.isEmpty { out[matchStem(n), default: []].append(it) } }
        return out
    }

    var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }

    var years: [Int] { Array(Set(items.compactMap(\.year))).sorted(by: >) }

    func items(for cat: Category) -> [Item] {
        switch cat {
        case .largest:
            return Array(items.filter { $0.size > 0 }.sorted { $0.size > $1.size }.prefix(1000))
        case .videos:
            return items.filter(\.isVideo).sorted { $0.size > $1.size }
        case .screenshots:
            return items.filter(\.isScreenshot)
        case .screenRecordings:
            return items.filter(\.isScreenRecording).sorted { $0.size > $1.size }
        case .bursts:
            return items.filter(\.isBurstExtra)
        case .blurry:
            let t = Float(blurThreshold)
            return items.filter { $0.isPhoto && !$0.isScreenshot && (blur[$0.id] ?? .infinity) < t }
                .sorted { (blur[$0.id] ?? 0) < (blur[$1.id] ?? 0) }
        case .similar:
            return similarGroups.flatMap { $0.dropFirst() }
        }
    }

    func items(year: Int) -> [Item] { items.filter { $0.year == year } }

    /// Bytes you'd free by deleting everything listed in a category
    /// (for duplicates: everything except the suggested keeper).
    func reclaimable(_ cat: Category) -> (count: Int, bytes: Int64) {
        let list = items(for: cat)
        return (list.count, list.reduce(0) { $0 + $1.bytes })
    }

    // MARK: Similar groups

    private func keepRank(_ a: Item, _ b: Item) -> Bool {
        if a.asset.isFavorite != b.asset.isFavorite { return a.asset.isFavorite }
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
            .map { $0.sorted(by: keepRank) }
            .sorted { ($0.first?.date ?? .distantPast) > ($1.first?.date ?? .distantPast) }
    }

    /// Videos with identical byte size and duration are treated as exact copies.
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

    // MARK: Deep scan (similar + blurry)

    func deepScan() async {
        guard scanProgress == nil else { return }
        let photos = items.filter { $0.isPhoto && !$0.isScreenshot }
        let assets = photos.map(\.asset)
        let dates = photos.map { $0.date?.timeIntervalSince1970 }

        // Photos that have a neighbour within the time window need a feature print.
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
        let chunk = 240
        var start = 0
        while start < photos.count {
            let end = min(start + chunk, photos.count)
            let range = Array(start..<end)
            let res: [(Int, Float?, VNFeaturePrintObservation?)] = await Task.detached(priority: .userInitiated) {
                let box = ResultBox()
                DispatchQueue.concurrentPerform(iterations: range.count) { k in
                    let i = range[k]
                    guard let cg = Analyzer.thumbnail(assets[i]) else { return }
                    let s = Analyzer.sharpness(cg)
                    let f = wantPrint[i] ? Analyzer.featurePrint(cg) : nil
                    box.add((i, s, f))
                }
                return box.items
            }.value
            for (i, s, f) in res { sharp[i] = s; prints[i] = f }
            start = end
            scanProgress = Double(start) / Double(photos.count) * 0.95
            scanStatus = "Looked at \(start.formatted()) of \(photos.count.formatted()) photos"
        }

        scanStatus = "Comparing neighbours…"
        let ids = photos.map(\.id)
        let allPrints = prints
        let found: [Pair] = await Task.detached(priority: .userInitiated) {
            var out: [Pair] = []
            for i in 0..<ids.count {
                guard let fi = allPrints[i], let di = dates[i] else { continue }
                var j = i + 1
                while j < ids.count, let dj = dates[j], dj - di <= 120 {
                    if let fj = allPrints[j] {
                        var d: Float = 9
                        if (try? fi.computeDistance(&d, to: fj)) != nil, d < 0.7 {
                            out.append(Pair(a: ids[i], b: ids[j], d: d))
                        }
                    }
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

    // MARK: Actions

    func delete(_ ids: Set<String>) async -> Bool {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(ids), options: nil)
        let toLog: [(String, Date)] = ids.compactMap { id in
            guard let it = item(id), let d = it.date else { return nil }
            let name = (it.filename?.isEmpty == false ? it.filename : nil) ?? Analyzer.sizeAndName(of: it.asset).1
            return name.map { ($0, d) }
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets)
            }
        } catch {
            // Cancelling the macOS confirmation also lands here.
            let ns = error as NSError
            if !(ns.domain == "PHPhotosErrorDomain" && ns.code == 3072) {
                errorMessage = "Couldn't delete: \(error.localizedDescription)"
            }
            return false
        }
        var log = DeletedLog.load()
        for (n, d) in toLog { log.add(filename: n, date: d) }
        log.save()
        deletedLog = log
        remove(ids)
        return true
    }

    private func remove(_ ids: Set<String>) {
        items.removeAll { ids.contains($0.id) }
        rebuildIndex()
        pairs.removeAll { ids.contains($0.a) || ids.contains($0.b) }
        for id in ids { blur[id] = nil }
        recomputeGroups()
        saveCache()
    }

    func addToAlbum(_ name: String, ids: Set<String>) async {
        let title = name.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(ids), options: nil)
        let existing = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var album: PHAssetCollection?
        existing.enumerateObjects { c, _, stop in
            if c.localizedTitle == title { album = c; stop.pointee = true }
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                if let album {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets(assets)
                } else {
                    PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title).addAssets(assets)
                }
            }
        } catch {
            errorMessage = "Couldn't add to album: \(error.localizedDescription)"
        }
    }

    /// Copies originals (and edited versions) into folder/YYYY/MM/. Returns the ids that were fully saved.
    func export(_ ids: [String], to folder: URL) async -> Set<String> {
        busy = "Saving copies to \(folder.lastPathComponent)…"
        busyProgress = 0
        defer { busy = nil; busyProgress = nil }
        var saved = Set<String>()
        let fm = FileManager.default
        let wanted: Set<PHAssetResourceType> = [.photo, .video, .pairedVideo, .fullSizePhoto, .fullSizeVideo,
                                                 .fullSizePairedVideo, .alternatePhoto]
        let edited: Set<PHAssetResourceType> = [.fullSizePhoto, .fullSizeVideo, .fullSizePairedVideo]
        let df = DateFormatter()
        df.dateFormat = "yyyy/MM"

        for (n, id) in ids.enumerated() {
            busyProgress = Double(n) / Double(max(ids.count, 1))
            guard let it = item(id) else { continue }
            let dir = folder.appendingPathComponent(it.date.map { df.string(from: $0) } ?? "Undated", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let resources = PHAssetResource.assetResources(for: it.asset).filter { wanted.contains($0.type) }
            guard !resources.isEmpty else { continue }
            var allOK = true
            for r in resources {
                var name = r.originalFilename
                if edited.contains(r.type) {
                    let u = URL(fileURLWithPath: name)
                    name = u.deletingPathExtension().lastPathComponent + "_edited." + u.pathExtension
                }
                let dest = uniqueURL(dir.appendingPathComponent(name))
                let o = PHAssetResourceRequestOptions()
                o.isNetworkAccessAllowed = true
                let ok: Bool = await withCheckedContinuation { cont in
                    PHAssetResourceManager.default().writeData(for: r, toFile: dest, options: o) { err in
                        cont.resume(returning: err == nil)
                    }
                }
                let size = (try? fm.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value ?? 0
                if !ok || size == 0 { allOK = false }
            }
            if allOK { saved.insert(id) }
        }
        return saved
    }

    private func uniqueURL(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let stem = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        var n = 2
        while true {
            let u = url.deletingLastPathComponent().appendingPathComponent("\(stem) (\(n))" + (ext.isEmpty ? "" : ".\(ext)"))
            if !fm.fileExists(atPath: u.path) { return u }
            n += 1
        }
    }
}

private final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var items: [(Int, Float?, VNFeaturePrintObservation?)] = []
    func add(_ x: (Int, Float?, VNFeaturePrintObservation?)) { lock.lock(); items.append(x); lock.unlock() }
}
