import Foundation
import Photos

struct Item: Identifiable, Hashable {
    let id: String
    let asset: PHAsset
    var size: Int64   // bytes on disk for all resources; -1 = not measured yet
    var filename: String?   // original filename, e.g. IMG_1234.HEIC

    init(asset: PHAsset, size: Int64, filename: String? = nil) {
        self.id = asset.localIdentifier
        self.asset = asset
        self.size = size
        self.filename = filename
    }

    /// Photos' internal UUID (the part of the local identifier before the first slash).
    var uuid: String { String(id.split(separator: "/").first ?? "") }

    static func == (a: Item, b: Item) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    var isVideo: Bool { asset.mediaType == .video }
    var isPhoto: Bool { asset.mediaType == .image }
    var date: Date? { asset.creationDate }
    var year: Int? { date.map { Calendar.current.component(.year, from: $0) } }
    var isScreenshot: Bool { asset.mediaSubtypes.contains(.photoScreenshot) }
    var isScreenRecording: Bool { asset.mediaSubtypes.contains(.videoScreenRecording) }
    var isBurstExtra: Bool { asset.burstIdentifier != nil && !asset.representsBurst }
    var pixels: Int { asset.pixelWidth * asset.pixelHeight }
    var bytes: Int64 { max(size, 0) }
}

struct Pair: Codable {
    let a: String
    let b: String
    let d: Float
}

enum Category: String, CaseIterable, Identifiable {
    case largest, videos, similar, screenshots, screenRecordings, bursts, blurry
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
        case .screenshots: return "Screenshots, oldest first. Most are only needed for a day."
        case .screenRecordings: return "Screen recordings, biggest first."
        case .bursts: return "Burst photos that aren't the chosen pick of their burst."
        case .blurry: return "Photos that look out of focus or shaky, blurriest first. Plain or dark scenes can show up too, so check them."
        }
    }

    var needsDeepScan: Bool { self == .similar || self == .blurry }
}

enum Nav: Hashable {
    case overview
    case phone
    case cat(Category)
    case year(Int)
}

struct Cache: Codable {
    var sizes: [String: Int64] = [:]
    var names: [String: String] = [:]
    var blur: [String: Float] = [:]
    var pairs: [Pair] = []
    var lastScan: Date?

    init() {}

    // Tolerant decoding so caches written by older versions still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sizes = try c.decodeIfPresent([String: Int64].self, forKey: .sizes) ?? [:]
        names = try c.decodeIfPresent([String: String].self, forKey: .names) ?? [:]
        blur = try c.decodeIfPresent([String: Float].self, forKey: .blur) ?? [:]
        pairs = try c.decodeIfPresent([Pair].self, forKey: .pairs) ?? []
        lastScan = try c.decodeIfPresent(Date.self, forKey: .lastScan)
    }

    static var url: URL { appSupport.appendingPathComponent("cache.json") }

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

var appSupport: URL {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PhotoTidy", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

/// Key used to recognise the same photo on the iPhone and on the Mac: the filename
/// without extension or edit markers (IMG_E1234 / IMG_O1234 -> IMG_1234), upper-cased.
func matchStem(_ filename: String) -> String {
    var stem = (filename as NSString).deletingPathExtension.uppercased()
    for marker in ["IMG_E", "IMG_O"] where stem.hasPrefix(marker) {
        let rest = stem.dropFirst(marker.count)
        if rest.first?.isNumber == true { stem = "IMG_" + rest }
    }
    return stem
}

/// Same moment, allowing for the iPhone reporting local time in a different time zone.
func sameMoment(_ a: Date, _ b: Date) -> Bool {
    let d = abs(a.timeIntervalSince(b))
    if d <= 120 { return true }
    guard d <= 15 * 3600 else { return false }
    let r = d.truncatingRemainder(dividingBy: 1800)   // half-hour time zones too
    return r <= 120 || r >= 1680
}

/// Everything PhotoTidy has deleted, so the iPhone screen can recognise those photos
/// even though they're no longer in the Mac library.
struct DeletedLog: Codable {
    var entries: [String: [Date]] = [:]   // stem -> capture dates

    static var url: URL { appSupport.appendingPathComponent("deleted.json") }
    static func load() -> DeletedLog {
        guard let d = try? Data(contentsOf: url), let l = try? JSONDecoder().decode(DeletedLog.self, from: d) else { return DeletedLog() }
        return l
    }
    func save() { if let d = try? JSONEncoder().encode(self) { try? d.write(to: DeletedLog.url, options: .atomic) } }

    mutating func add(filename: String, date: Date) { entries[matchStem(filename), default: []].append(date) }
    func contains(filename: String, date: Date) -> Bool {
        entries[matchStem(filename)]?.contains { sameMoment($0, date) } ?? false
    }
}
