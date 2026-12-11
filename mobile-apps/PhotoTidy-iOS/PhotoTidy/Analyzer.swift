import UIKit
import Photos
import Vision
import AVFoundation

/// Background-safe helpers for measuring and analysing assets.
enum Analyzer {
    static func fileSize(of asset: PHAsset) -> Int64 {
        PHAssetResource.assetResources(for: asset).reduce(Int64(0)) { sum, r in
            sum + ((r.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0)
        }
    }

    /// Synchronous small thumbnail. Call from a background thread.
    static func thumbnail(_ asset: PHAsset, side: CGFloat = 384) -> CGImage? {
        let o = PHImageRequestOptions()
        o.isSynchronous = true
        o.deliveryMode = .highQualityFormat
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = false
        var out: CGImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                              contentMode: .aspectFit, options: o) { img, _ in
            out = img?.cgImage
        }
        return out
    }

    /// Variance of the Laplacian on a 256px greyscale copy. Low = blurry.
    /// Calibrated on real photos: sharp ones score ~500-2500, soft ones under ~100.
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

    /// 64-bit difference hash: a cheap fingerprint that matches exact and near-exact copies.
    /// Used when Vision's feature print isn't available (e.g. in the Simulator).
    static func dHash(_ img: CGImage) -> UInt64 {
        let w = 9, h = 8
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return 0 }
        let p = data.bindMemory(to: UInt8.self, capacity: w * h)
        var hash: UInt64 = 0
        for y in 0..<h { for x in 0..<8 { hash = (hash << 1) | (p[y * w + x] > p[y * w + x + 1] ? 1 : 0) } }
        return hash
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
    private let cache = NSCache<NSString, UIImage>()

    init() { cache.countLimit = 1500 }

    func image(for asset: PHAsset, side: CGFloat) async -> UIImage? {
        let key = "\(asset.localIdentifier)|\(Int(side))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let img: UIImage? = await withCheckedContinuation { cont in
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
