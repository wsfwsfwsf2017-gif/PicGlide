import Testing
import CoreGraphics
import Foundation
@testable import PicGlideCore

private func page(_ offset: Int, height: Int = 100) throws -> CGImage {
    let width = 64
    let ctx = try ImageRenderer.context(width: width, height: height)
    let bytes = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
    for y in 0..<height {
        let row = y < 9 ? y : y >= height-7 ? 600 + y-height : y+offset
        for x in 0..<width {
            let p = (y*width+x)*4
            bytes[p] = UInt8(truncatingIfNeeded: row*31 + (row*x)%79)
            bytes[p+1] = UInt8(truncatingIfNeeded: row*47 + x*13)
            bytes[p+2] = UInt8(truncatingIfNeeded: row*73 + x)
            bytes[p+3] = 255
        }
    }
    return try #require(ctx.makeImage())
}

private func pixels(_ image: CGImage) throws -> Data {
    let ctx = try ImageRenderer.context(width: image.width, height: image.height)
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return Data(bytes: try #require(ctx.data), count: ctx.bytesPerRow*image.height)
}

@Test func scrollRetainsFixedBarsOnceAndRecoversAfterMiss() throws {
    var stitch = try ScrollStitcher(first: page(0))
    #expect(try stitch.append(page(0)) == .duplicate)
    #expect(try stitch.append(page(22)) == .appended)
    #expect(try stitch.append(page(170)) == .mismatch)
    #expect(try stitch.append(page(50)) == .appended)
    #expect(stitch.height == 150)
    #expect(try pixels(stitch.image()) == pixels(page(0, height: 150)))
    #expect(try stitch.image(maxDimension: 75).height == 75)
}

@Test func scrollStopsBeforeExceedingLimit() throws {
    var stitch = try ScrollStitcher(first: page(0), pixelLimit: 64*110)
    #expect(try stitch.append(page(22)) == .limit)
    #expect(try pixels(stitch.image()) == pixels(page(0)))
    #expect(throws: (any Error).self) { try ScrollStitcher(first: page(0), pixelLimit: 1) }
}

@Test func scrollRejectsNearRepeatingRowsWithoutOverlap() throws {
    func stripedPage(_ offset: Int) throws -> CGImage {
        let context = try ImageRenderer.context(width: 200, height: 120)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 120))
        for row in 0..<120 {
            let y = offset + row
            context.setFillColor(red: CGFloat(y * 37 % 253) / 255,
                                 green: CGFloat(y * 19 % 239) / 255, blue: 0, alpha: 1)
            context.fill(CGRect(x: 80, y: 119 - row, width: 60, height: 1))
        }
        return try #require(context.makeImage())
    }
    var stitch = try ScrollStitcher(first: stripedPage(80))
    #expect(try stitch.append(stripedPage(240)) == .mismatch)
    #expect(stitch.height == 120)
    #expect(try stitch.append(stripedPage(120)) == .appended)
    #expect(stitch.height == 160)
}
