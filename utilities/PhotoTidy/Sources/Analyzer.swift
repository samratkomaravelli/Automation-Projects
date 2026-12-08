import AppKit
import Photos
import Vision

/// Background-safe helpers for measuring and analysing assets.
enum Analyzer {
    /// Total bytes of all resources, plus the original filename of the main photo or video.
    static func sizeAndName(of asset: PHAsset) -> (Int64, String?) {
        let res = PHAssetResource.assetResources(for: asset)
        let size = res.reduce(Int64(0)) { sum, r in
            sum + ((r.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0)
        }
        let main = res.first { $0.type == .photo || $0.type == .video } ?? res.first
        return (size, main?.originalFilename)
    }

    /// Synchronous small thumbnail as a CGImage. Call from a background thread.
    static func thumbnail(_ asset: PHAsset, side: CGFloat = 384) -> CGImage? {
        let o = PHImageRequestOptions()
        o.isSynchronous = true
        o.deliveryMode = .highQualityFormat
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = true
        var out: CGImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                              contentMode: .aspectFit, options: o) { img, _ in
            out = img?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return out
    }

    /// Variance of the Laplacian on a 256px greyscale copy. Low = blurry.
    /// Calibrated: sharp photos score ~500-2500, soft ones under ~100.
    static func sharpness(_ img: CGImage) -> Float {
        let side = 256
        let w: Int, h: Int
        if img.width >= img.height { w = side; h = max(16, side * img.height / max(img.width, 1)) }
        else { h = side; w = max(16, side * img.width / max(img.height, 1)) }
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return 0 }
        let bpr = ctx.bytesPerRow
        let p = data.bindMemory(to: UInt8.self, capacity: bpr * h)
        var s = 0.0, s2 = 0.0, n = 0.0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * bpr + x
                let c = 4 * Double(p[i]) - Double(p[i - bpr]) - Double(p[i + bpr]) - Double(p[i - 1]) - Double(p[i + 1])
                s += c; s2 += c * c; n += 1
            }
        }
        guard n > 0 else { return 0 }
        let m = s / n
        return Float(s2 / n - m * m)
    }

    /// Vision feature print. Distances: near-duplicates ~0.05-0.35, different shots 0.5+.
    static func featurePrint(_ img: CGImage) -> VNFeaturePrintObservation? {
        let r = VNGenerateImageFeaturePrintRequest()
        r.revision = VNGenerateImageFeaturePrintRequestRevision2
        r.imageCropAndScaleOption = .scaleFill
        try? VNImageRequestHandler(cgImage: img, options: [:]).perform([r])
        return r.results?.first
    }
}

/// Async thumbnail loading for the UI, with an in-memory cache.
final class Thumbs {
    static let shared = Thumbs()
    private let manager = PHCachingImageManager()
    private let cache = NSCache<NSString, NSImage>()

    init() { cache.countLimit = 3000 }

    func image(for asset: PHAsset, side: CGFloat) async -> NSImage? {
        let key = "\(asset.localIdentifier)|\(Int(side))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let img: NSImage? = await withCheckedContinuation { cont in
            let o = PHImageRequestOptions()
            o.deliveryMode = .highQualityFormat
            o.resizeMode = .fast
            o.isNetworkAccessAllowed = true
            manager.requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                 contentMode: .aspectFill, options: o) { img, _ in
                cont.resume(returning: img)
            }
        }
        if let img { cache.setObject(img, forKey: key) }
        return img
    }

    /// Square crop around a person's key face, from the unedited photo.
    func face(_ person: Person) async -> NSImage? {
        guard let uuid = person.faceAsset else { return nil }
        let key = "face|\(person.id)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: ["\(uuid)/L0/001"], options: nil).firstObject
        else { return nil }
        let full: NSImage? = await withCheckedContinuation { cont in
            let o = PHImageRequestOptions()
            o.version = .original
            o.deliveryMode = .highQualityFormat
            o.resizeMode = .fast
            o.isNetworkAccessAllowed = true
            manager.requestImage(for: asset, targetSize: CGSize(width: 900, height: 900),
                                 contentMode: .aspectFit, options: o) { img, _ in cont.resume(returning: img) }
        }
        guard let full, let cg = full.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let W = Double(cg.width), H = Double(cg.height)
        // Face position is 0-1 with origin bottom-left; CGImage cropping uses top-left.
        let side = max(person.size * max(W, H) * 1.6, 40)
        var r = CGRect(x: person.centerX * W - side / 2, y: (1 - person.centerY) * H - side / 2, width: side, height: side)
        r = r.intersection(CGRect(x: 0, y: 0, width: W, height: H))
        guard !r.isNull, let crop = cg.cropping(to: r) else { return nil }
        let img = NSImage(cgImage: crop, size: .zero)
        cache.setObject(img, forKey: key)
        return img
    }

    func playerItem(for asset: PHAsset) async -> AVPlayerItem? {
        await withCheckedContinuation { cont in
            let o = PHVideoRequestOptions()
            o.isNetworkAccessAllowed = true
            o.deliveryMode = .automatic
            PHImageManager.default().requestPlayerItem(forVideo: asset, options: o) { item, _ in
                cont.resume(returning: item)
            }
        }
    }
}

import AVFoundation
