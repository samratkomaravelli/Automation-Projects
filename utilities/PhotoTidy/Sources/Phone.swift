import AppKit
import ImageCaptureCore

/// Rules for photos that must stay on the iPhone even if they're already on the Mac.
struct KeepRules: Codable, Equatable {
    var years: Set<Int> = []
    var people: Set<String> = []   // Photos person ids
    var favorites = true
    var recentDays = 30          // 0 = off

    static let key = "keepRules"
    static func load() -> KeepRules {
        guard let d = UserDefaults.standard.data(forKey: key),
              let r = try? JSONDecoder().decode(KeepRules.self, from: d) else { return KeepRules() }
        return r
    }
    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: KeepRules.key) } }
}

struct PhoneFile: Identifiable {
    enum Place { case onMac(String), deletedOnMac, onlyPhone }

    let id: ObjectIdentifier
    let file: ICCameraFile
    let name: String
    let date: Date?
    let size: Int64
    let isVideo: Bool
    var place: Place = .onlyPhone
    var keepReason: String?

    init(_ f: ICCameraFile) {
        id = ObjectIdentifier(f)
        file = f
        name = f.name ?? f.originalFilename ?? "?"
        date = f.creationDate ?? f.fileCreationDate
        size = Int64(f.fileSize)
        let ext = (name as NSString).pathExtension.lowercased()
        isVideo = ["mov", "mp4", "m4v", "avi", "3gp"].contains(ext)
    }

    var year: Int? { date.map { Calendar.current.component(.year, from: $0) } }
    var macItemId: String? { if case .onMac(let id) = place { return id }; return nil }
}

enum PhoneTab: String, CaseIterable, Identifiable {
    case removable = "Safe to remove", kept = "Kept by your rules", onlyPhone = "Only on iPhone"
    var id: String { rawValue }
}

@MainActor
final class PhoneManager: NSObject, ObservableObject {
    enum State: Equatable { case searching, connecting(String), locked(String), loading(String, Double), ready, failed(String) }

    @Published private(set) var state: State = .searching
    @Published private(set) var deviceName = ""
    @Published private(set) var files: [PhoneFile] = []
    @Published var rules = KeepRules.load() { didSet { if rules != oldValue { rules.save() } } }
    @Published private(set) var people: PeopleIndex?
    @Published private(set) var peopleError: String?
    @Published var busy: String?
    @Published var busyProgress: Double?
    @Published var busyDetail: String?          // e.g. "1,200 of 3,000 removed · about 4 min left"
    @Published var canStop = false
    private var stopRequested = false

    func requestStop() { stopRequested = true; busyDetail = "Stopping after this batch…" }

    private var browser: ICDeviceBrowser?
    private var camera: ICCameraDevice?
    private var progressTimer: Timer?
    private var thumbWaiters: [ObjectIdentifier: [CheckedContinuation<NSImage?, Never>]] = [:]
    private let thumbCache = NSCache<NSString, NSImage>()

    // MARK: Lifecycle

    func start() {
        guard browser == nil else { return }
        let b = ICDeviceBrowser()
        b.delegate = self
        let mask = ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue
        b.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: mask)!
        b.start()
        browser = b
        if people == nil { loadPeople() }
    }

    func loadPeople() {
        peopleError = nil
        Task.detached(priority: .utility) {
            do {
                let idx = try PeopleIndex.load()
                await MainActor.run { self.people = idx }
            } catch PeopleIndex.LoadError.noAccess {
                await MainActor.run { self.peopleError = "noAccess" }
            } catch {
                await MainActor.run { self.peopleError = "\(error)" }
            }
        }
    }

    private func attach(_ cam: ICCameraDevice) {
        guard camera == nil else { return }
        camera = cam
        deviceName = cam.name ?? "iPhone"
        cam.delegate = self
        state = .connecting(deviceName)
        cam.requestOpenSession()
    }

    private func detach() {
        progressTimer?.invalidate()
        camera = nil
        files = []
        deviceName = ""
        state = .searching
    }

    private func startProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let cam = self.camera else { return }
                if case .loading = self.state {
                    self.state = .loading(self.deviceName, Double(cam.contentCatalogPercentCompleted) / 100)
                }
            }
        }
    }

    private func refreshFiles() {
        guard let cam = camera else { return }
        let media = (cam.mediaFiles ?? []).compactMap { $0 as? ICCameraFile }
            .filter { !["aae", "plist"].contains((($0.name ?? "") as NSString).pathExtension.lowercased()) }
        files = media.map(PhoneFile.init)
    }

    // MARK: Matching

    /// Decides for every iPhone file whether it's already on the Mac and whether a rule keeps it.
    func classify(with lib: Library) {
        let idx = lib.stemIndex()
        let cutoff = rules.recentDays > 0 ? Date().addingTimeInterval(-Double(rules.recentDays) * 86_400) : nil
        var out = files
        for i in out.indices {
            var f = out[i]
            f.place = .onlyPhone
            if let d = f.date {
                if let m = idx[matchStem(f.name)]?.first(where: { $0.date.map { sameMoment($0, d) } ?? false }) {
                    f.place = .onMac(m.id)
                } else if lib.deletedLog.contains(filename: f.name, date: d) {
                    f.place = .deletedOnMac
                }
            }
            f.keepReason = keepReason(f, lib: lib, cutoff: cutoff)
            out[i] = f
        }
        files = out
    }

    private func keepReason(_ f: PhoneFile, lib: Library, cutoff: Date?) -> String? {
        if let y = f.year, rules.years.contains(y) { return "Year \(y)" }
        if let cutoff, let d = f.date, d > cutoff { return "Last \(rules.recentDays) days" }
        if let id = f.macItemId, let item = lib.item(id) {
            if rules.favorites && item.asset.isFavorite { return "Favourite" }
            if !rules.people.isEmpty, let p = people, let ids = p.peopleByAsset[item.uuid],
               let hit = ids.first(where: { rules.people.contains($0) }) {
                return p.byId[hit]?.name ?? "a person you picked"
            }
        }
        return nil
    }

    func files(in tab: PhoneTab) -> [PhoneFile] {
        switch tab {
        case .removable:
            return files.filter { f in
                guard f.keepReason == nil else { return false }
                if case .onlyPhone = f.place { return false }
                return true
            }
        case .kept: return files.filter { $0.keepReason != nil }
        case .onlyPhone:
            return files.filter { f in
                if f.keepReason != nil { return false }
                if case .onlyPhone = f.place { return true }
                return false
            }
        }
    }

    var phoneYears: [Int] { Array(Set(files.compactMap(\.year))).sorted(by: >) }

    // MARK: Thumbnails

    func thumbnail(for f: PhoneFile) async -> NSImage? {
        let key = "\(f.id.hashValue)" as NSString
        if let hit = thumbCache.object(forKey: key) { return hit }
        if let cg = f.file.thumbnail {
            let img = NSImage(cgImage: cg, size: .zero)
            thumbCache.setObject(img, forKey: key)
            return img
        }
        let img: NSImage? = await withCheckedContinuation { cont in
            let first = thumbWaiters[f.id] == nil
            thumbWaiters[f.id, default: []].append(cont)
            if first { f.file.requestThumbnail() }
        }
        if let img { thumbCache.setObject(img, forKey: key) }
        return img
    }

    // MARK: Deleting

    /// Deletes files from the iPhone in small batches, reporting count and time left.
    /// Returns how many are gone afterwards, how many failed, and whether you stopped it.
    func delete(_ targets: [PhoneFile]) async -> (removed: Int, failed: Int, stopped: Bool) {
        guard let cam = camera else { return (0, targets.count, false) }
        let total = targets.count
        busy = "Removing \(total.formatted()) items from \(deviceName)"
        busyProgress = 0
        busyDetail = "Starting…"
        canStop = true
        stopRequested = false
        defer { busy = nil; busyProgress = nil; busyDetail = nil; canStop = false }

        let started = Date()
        var processed = 0
        var failed = 0
        for batch in targets.map(\.file).chunked(20) {
            if stopRequested { break }
            let batchFailed: Int = await withCheckedContinuation { cont in
                var resumed = false
                var bad = 0
                let finish = { (n: Int) in if !resumed { resumed = true; cont.resume(returning: n) } }
                let p = cam.requestDeleteFiles(batch,
                                               deleteFailed: { errs in bad += errs.count },
                                               completion: { _, _ in DispatchQueue.main.async { finish(bad) } })
                if p == nil { finish(batch.count) }
            }
            processed += batch.count
            failed += batchFailed
            busyProgress = Double(processed) / Double(total)
            busyDetail = progressLine(done: processed - failed, processed: processed, total: total,
                                      failed: failed, elapsed: Date().timeIntervalSince(started))
        }

        let gone = Set(targets.map(\.id))
        refreshFiles()
        let stillThere = files.filter { gone.contains($0.id) }.count
        return (total - stillThere, stillThere, stopRequested && processed < total)
    }

    private func progressLine(done: Int, processed: Int, total: Int, failed: Int, elapsed: TimeInterval) -> String {
        var line = "\(done.formatted()) of \(total.formatted()) removed"
        if failed > 0 { line += " · \(failed.formatted()) failed" }
        let remaining = total - processed
        guard remaining > 0, processed > 0, elapsed > 1 else { return line }
        let secondsLeft = elapsed / Double(processed) * Double(remaining)
        return line + " · " + timeLeft(secondsLeft)
    }

    private func timeLeft(_ s: TimeInterval) -> String {
        if s < 60 { return "less than a minute left" }
        let f = DateComponentsFormatter()
        f.allowedUnits = s >= 3600 ? [.hour, .minute] : [.minute]
        f.unitsStyle = .full
        f.maximumUnitCount = 2
        return "about \(f.string(from: s) ?? "") left"
    }
}

// MARK: - ImageCaptureCore delegates (called on the main thread)

extension PhoneManager: ICDeviceBrowserDelegate {
    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        MainActor.assumeIsolated {
            if let cam = device as? ICCameraDevice { attach(cam) }
        }
    }

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        MainActor.assumeIsolated {
            if device === camera { detach() }
        }
    }
}

extension PhoneManager: ICCameraDeviceDelegate {
    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        MainActor.assumeIsolated {
            if error != nil {
                state = .locked(deviceName)
            } else {
                state = .loading(deviceName, 0)
                startProgressTimer()
            }
        }
    }

    nonisolated func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        MainActor.assumeIsolated {
            progressTimer?.invalidate()
            refreshFiles()
            state = .ready
        }
    }

    nonisolated func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
        MainActor.assumeIsolated { state = .locked(deviceName) }
    }

    nonisolated func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {
        MainActor.assumeIsolated {
            state = .loading(deviceName, 0)
            startProgressTimer()
            (device as? ICCameraDevice)?.requestOpenSession()
        }
    }

    nonisolated func didRemove(_ device: ICDevice) {
        MainActor.assumeIsolated { detach() }
    }

    nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}
    nonisolated func device(_ device: ICDevice, didEncounterError error: Error?) {}

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        MainActor.assumeIsolated { if state == .ready { refreshFiles() } }
    }

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?,
                                  for item: ICCameraItem, error: Error?) {
        MainActor.assumeIsolated {
            let img = thumbnail.map { NSImage(cgImage: $0, size: .zero) }
            for c in thumbWaiters.removeValue(forKey: ObjectIdentifier(item)) ?? [] { c.resume(returning: img) }
        }
    }

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?,
                                  for item: ICCameraItem, error: Error?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    nonisolated func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
}
