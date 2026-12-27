import CoreGraphics

/// Input images share a viewport. Only the newly exposed rows survive each append.
public struct ScrollStitcher {
    public enum Step: Equatable { case appended, duplicate, mismatch, limit }
    public static let pixelLimit = 40_000_000
    public let width: Int
    public private(set) var height: Int
    private let frameHeight: Int
    private var previous: [UInt8]
    private var strips: [CGImage]
    private var footer: CGImage?
    private var fixedBottom: Int?
    private let limit: Int

    public init(first: CGImage, pixelLimit: Int = Self.pixelLimit) throws {
        guard first.width <= pixelLimit / first.height else { throw PicGlideError.invalidImage }
        width = first.width
        height = first.height
        frameHeight = first.height
        limit = pixelLimit
        previous = try Self.samples(first)
        strips = [first]
    }

    private static let columns = 32
    private static func samples(_ image: CGImage) throws -> [UInt8] {
        let context = try ImageRenderer.context(width: columns, height: image.height)
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: image.height))
        guard let data = context.data else { throw PicGlideError.invalidImage }
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: context.bytesPerRow * image.height))
    }

    public mutating func append(_ frame: CGImage) throws -> Step {
        guard frame.width == width, frame.height == frameHeight else { return .mismatch }
        let next = try Self.samples(frame)
        if previous == next { return .duplicate }
        let stride = Self.columns * 4
        func matches(_ a: Int, _ b: Int, tolerance: Int = 10) -> Bool {
            var bad = 0
            for column in 0..<Self.columns {
                let p = a * stride + column * 4, q = b * stride + column * 4
                for c in 0..<3 where abs(Int(previous[p+c]) - Int(next[q+c])) > tolerance {
                    bad += 1; break
                }
                if bad > 3 { return false }
            }
            return true
        }
        var top = 0, end = frameHeight
        while top < end && matches(top, top) { top += 1 }
        if top == end { return .duplicate }
        while end > top && matches(end - 1, end - 1) { end -= 1 }
        let minOverlap = max(8, min(64, (end - top) / 5))
        guard end - top > minOverlap else { return .mismatch }

        // Compare moving rows only. Blank backgrounds alone cannot establish an offset.
        var best = 0, bestScore = 0, runnerUp = 0
        for shift in 1...(end - top - minOverlap) {
            let overlap = end - top - shift
            var hits = 0, evidence = 0, checked = 0
            for n in 0..<min(overlap, 32) {
                let y = top + n * overlap / min(overlap, 32)
                if matches(y + shift, y) {
                    hits += 1
                    // Near-repeating rows can pass the broad similarity check even without overlap.
                    if evidence < 3, !matches(y, y), matches(y + shift, y, tolerance: 3) { evidence += 1 }
                }
                checked += 1
                if checked - hits > 3 { break }
            }
            guard checked == min(overlap, 32), hits * 10 >= checked * 9, evidence >= 3 else { continue }
            let score = hits * 100 / checked
            if score > bestScore { runnerUp = bestScore; bestScore = score; best = shift }
            else { runnerUp = max(runnerUp, score) }
        }
        guard best > 0, bestScore - runnerUp >= 3 else { return .mismatch }
        guard height + best <= limit / width else { return .limit }
        let bottom = min(fixedBottom ?? frameHeight, frameHeight - end)
        let split = frameHeight - bottom
        guard split >= best, let strip = frame.cropping(to: CGRect(x: 0, y: split-best, width: width, height: best))
        else { return .mismatch }
        if fixedBottom == nil, bottom > 0 {
            guard let first = strips.first,
                  let body = first.cropping(to: CGRect(x: 0, y: 0, width: width, height: split)),
                  let tail = first.cropping(to: CGRect(x: 0, y: split, width: width, height: bottom))
            else { throw PicGlideError.invalidImage }
            strips = [body]; footer = tail
        } else if let fixedBottom, bottom < fixedBottom, let footer {
            // A white margin can look like a fixed footer until text scrolls into it.
            let released = fixedBottom - bottom
            guard let body = footer.cropping(to: CGRect(x: 0, y: 0, width: width, height: released))
            else { throw PicGlideError.invalidImage }
            strips.append(body)
            self.footer = bottom == 0 ? nil : footer.cropping(to: CGRect(x: 0, y: released, width: width, height: bottom))
        }
        fixedBottom = bottom
        // CGImage crops can retain their full backing frame. Copy only the new strip.
        let context = try ImageRenderer.context(width: width, height: best)
        context.draw(strip, in: CGRect(x: 0, y: 0, width: width, height: best))
        guard let copy = context.makeImage() else { throw PicGlideError.invalidImage }
        strips.append(copy); previous = next; height += best
        return height == limit / width ? .limit : .appended
    }

    public func image(maxDimension: Int? = nil) throws -> CGImage {
        let scale = min(1, CGFloat(maxDimension ?? max(width, height)) / CGFloat(max(width, height)))
        let context = try ImageRenderer.context(width: max(1, Int((CGFloat(width)*scale).rounded())),
                                                height: max(1, Int((CGFloat(height)*scale).rounded())))
        context.scaleBy(x: CGFloat(context.width)/CGFloat(width), y: CGFloat(context.height)/CGFloat(height))
        var y = height
        for image in strips + (footer.map { [$0] } ?? []) {
            y -= image.height
            context.draw(image, in: CGRect(x: 0, y: y, width: width, height: image.height))
        }
        guard let result = context.makeImage() else { throw PicGlideError.invalidImage }
        return result
    }
}
