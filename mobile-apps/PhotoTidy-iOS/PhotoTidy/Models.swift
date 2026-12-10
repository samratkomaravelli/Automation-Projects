import Foundation
import Photos

struct Item: Identifiable, Hashable {
    let id: String
    let asset: PHAsset
    var size: Int64   // bytes on the iPhone for all resources; -1 = not measured yet

    init(asset: PHAsset, size: Int64) {
        self.id = asset.localIdentifier
        self.asset = asset
        self.size = size
    }

    static func == (a: Item, b: Item) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    var isVideo: Bool { asset.mediaType == .video }
    var isPhoto: Bool { asset.mediaType == .image }
    var date: Date? { asset.creationDate }
    var year: Int? { date.map { Calendar.current.component(.year, from: $0) } }
    var isScreenshot: Bool { asset.mediaSubtypes.contains(.photoScreenshot) }
    var isScreenRecording: Bool { asset.mediaSubtypes.contains(.videoScreenRecording) }
    var isBurstExtra: Bool { asset.burstIdentifier != nil && !asset.representsBurst }
    var isFavorite: Bool { asset.isFavorite }
    var pixels: Int { asset.pixelWidth * asset.pixelHeight }
    var bytes: Int64 { max(size, 0) }
}

struct Pair: Codable {
    let a: String
    let b: String
    let d: Float
}

enum Category: String, CaseIterable, Identifiable, Hashable {
    case videos, similar, screenshots, largest, screenRecordings, bursts, blurry
    var id: String { rawValue }

    var title: String {
        switch self {
        case .largest: return "Largest items"
        case .videos: return "Videos"
        case .similar: return "Duplicates & similar"
        case .screenshots: return "Screenshots"
        case .screenRecordings: return "Screen recordings"
        case .bursts: return "Burst extras"
        case .blurry: return "Blurry photos"
        }
    }

    var icon: String {
        switch self {
        case .largest: return "arrow.up.circle"
        case .videos: return "video"
        case .similar: return "square.on.square"
        case .screenshots: return "camera.viewfinder"
        case .screenRecordings: return "record.circle"
        case .bursts: return "square.stack.3d.down.right"
        case .blurry: return "aqi.medium"
        }
    }

    var blurb: String {
        switch self {
        case .largest: return "The 1,000 biggest photos and videos, biggest first."
        case .videos: return "All videos, biggest first. Usually where most of the space goes."
        case .similar: return "Exact copies and near-identical shots taken moments apart. The best one in each group is marked Keep."
        case .screenshots: return "Screenshots, oldest first."
        case .screenRecordings: return "Screen recordings, biggest first."
        case .bursts: return "Burst photos that aren't the chosen pick of their burst."
        case .blurry: return "Photos that look out of focus or shaky, blurriest first. Plain or dark scenes can show up too, so check them."
        }
    }

    var needsScan: Bool { self == .similar || self == .blurry }
}

enum Route: Hashable {
    case category(Category)
    case year(Int)
}

struct Cache: Codable {
    var sizes: [String: Int64] = [:]
    var blur: [String: Float] = [:]
    var pairs: [Pair] = []
    var lastScan: Date?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sizes = try c.decodeIfPresent([String: Int64].self, forKey: .sizes) ?? [:]
        blur = try c.decodeIfPresent([String: Float].self, forKey: .blur) ?? [:]
        pairs = try c.decodeIfPresent([Pair].self, forKey: .pairs) ?? []
        lastScan = try c.decodeIfPresent(Date.self, forKey: .lastScan)
    }

    static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("cache.json")
    }

    static func load() -> Cache {
        guard let data = try? Data(contentsOf: url),
              let c = try? JSONDecoder().decode(Cache.self, from: data) else { return Cache() }
        return c
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { try? data.write(to: Cache.url, options: .atomic) }
    }
}

func fmtBytes(_ b: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
}

func fmtDuration(_ t: TimeInterval) -> String {
    let s = Int(t.rounded())
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
                     : String(format: "%d:%02d", s / 60, s % 60)
}

extension Array {
    func chunked(_ n: Int) -> [[Element]] {
        stride(from: 0, to: count, by: n).map { Array(self[$0..<Swift.min($0 + n, count)]) }
    }
}
