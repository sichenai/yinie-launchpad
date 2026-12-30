import AppKit

// Owned by a single grid. The main thread owns the requests and the cache.
// Only the URL and the target pixel size are needed to paint an icon.
final class TileBitmaps {
    private final class Request {
        let operation = BlockOperation()
        let id: String
        init(id:String) { self.id=id }
        var callbacks = [(CGImage) -> Void]()
    }

    private let images = NSCache<NSString, CGImage>()
    private let workers = OperationQueue()
    private var pending = [String: Request]()
    private var currentRevision: Int?

    init() {
        images.totalCostLimit = 48 * 1024 * 1024
        images.countLimit = 384
        workers.name = "PinchGrid.TileBitmaps"
        workers.maxConcurrentOperationCount = 2
        workers.qualityOfService = .userInitiated
    }

    deinit { workers.cancelAllOperations() }

    private func key(_ tile: Tile, _ pixels: Int, _ revision: Int) -> String {
        "\(revision):\(pixels):\(tile.id)"
    }

    func cached(_ tile: Tile, pixels: Int, revision: Int) -> CGImage? {
        images.object(forKey: key(tile, pixels, revision) as NSString)
    }

    func prioritize(_ items: ArraySlice<Tile>) {
        guard !pending.isEmpty else {return}
        let ids=Set(items.flatMap { $0.contents.map { Array($0.prefix(9)) } ?? [$0] }.map(\.id))
        for task in pending.values where !task.operation.isExecuting {
            task.operation.queuePriority=ids.contains(task.id) ? .high : .low
        }
    }

    func invalidate() {
        workers.cancelAllOperations()
        pending.removeAll()
        images.removeAllObjects()
        currentRevision = nil
    }

    func request(_ tile: Tile, pixels: Int, revision: Int, library: Library,
                 priority: Bool, ready: @escaping (CGImage) -> Void) {
        guard pixels > 0, pixels <= 1024, let url = library.urls[tile.id] else { return }
        if currentRevision != revision {
            if currentRevision != nil { invalidate() }
            currentRevision = revision
        }
        let token = key(tile, pixels, revision)
        if let image = images.object(forKey: token as NSString) {
            ready(image)
            return
        }
        if let queued = pending[token] {
            queued.callbacks.append(ready)
            if priority { queued.operation.queuePriority = .high }
            return
        }

        let item = Request(id:tile.id)
        item.callbacks.append(ready)
        pending[token] = item
        let operation = item.operation
        let id = tile.id
        operation.queuePriority = priority ? .high : .low
        operation.addExecutionBlock { [weak self, weak operation, weak library] in
            guard let operation = operation, !operation.isCancelled else { return }
            let image = autoreleasepool { TileBitmaps.raster(url, pixels: pixels) }
            guard !operation.isCancelled else { return }
            DispatchQueue.main.async { [weak self, weak library] in
                // A replacement can have the same key after explicit invalidation.
                guard let self = self, let request = self.pending[token],
                      request.operation === operation else { return }
                self.pending[token] = nil
                guard let image = image, library?.iconRevision == revision,
                      library?.urls[id] == url else { return }
                self.images.setObject(image, forKey: token as NSString,
                                      cost: image.bytesPerRow * image.height)
                for callback in request.callbacks { callback(image) }
            }
        }
        workers.addOperation(operation)
    }

    private static func raster(_ url: URL, pixels: Int) -> CGImage? {
        let icon = NSWorkspace.shared.icon(forFile: url.resolvingSymlinksInPath().path)
        let format = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let bitmap = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: format) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        bitmap.clear(rect)
        let previous = NSGraphicsContext.current
        defer { NSGraphicsContext.current = previous }
        let context = NSGraphicsContext(cgContext: bitmap, flipped: false)
        context.imageInterpolation = .high
        NSGraphicsContext.current = context
        icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                  respectFlipped: false, hints: nil)
        return bitmap.makeImage()
    }
}
