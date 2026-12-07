import AppKit
import Testing
import PicGlideCore
@testable import PicGlideApp

@MainActor @Test func captureSelectionAndClipboard() async throws {
    _ = NSApplication.shared
    let delegate = AppDelegate()
    let clipboard = NSPasteboard.withUniqueName()
    defer { clipboard.releaseGlobally() }
    try #require(!NSScreen.screens.isEmpty)
    for screen in NSScreen.screens {
        let id = try #require(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32)
        let scale = screen.backingScaleFactor
        let size = screen.frame.size
        let ctx = try ImageRenderer.context(width: Int(size.width * scale), height: Int(size.height * scale))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        // Vary the rows in the scroll fixture without touching the annotation sample.
        for y in 0..<ctx.height {
            ctx.setFillColor(red: CGFloat(y*37 % 253)/255, green: CGFloat(y*19 % 239)/255, blue: 0, alpha: 1)
            ctx.fill(CGRect(x: Int(180*scale), y: y, width: Int(60*scale), height: 1))
        }
        let source = try #require(ctx.makeImage())
        let frozen = CaptureScreen(screen: screen, displayID: id, windows: [], source: source, quartzBounds: CGDisplayBounds(id))
        let session = CaptureSession(delegate: delegate, scrolling: false, clipboard: clipboard)
        session.present(frozen)
        defer { session.cancel() }
        let selection = try #require(session.selection)
        let panel = try #require(selection.window)
        panel.contentView?.layoutSubtreeIfNeeded()
        let originalID = delegate.model.imageID
        func mouse(_ type: NSEvent.EventType, _ x: Int, _ y: Int, clicks: Int = 1) throws {
            let p = selection.convert(CGPoint(x: x, y: y), to: nil)
            let e = try #require(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                          windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
            panel.sendEvent(e)
        }
        try mouse(.leftMouseDown, 100, 80)
        try mouse(.leftMouseDragged, 300, 200)
        try mouse(.leftMouseUp, 300, 200)
        #expect(selection.region == CGRect(x: 100, y: 80, width: 200, height: 120))
        panel.contentView?.layoutSubtreeIfNeeded()
        let tools = CursorRegionView.regions(in: selection)
        let names = Set(tools.map(\.helpText))
        #expect(Set(["画框", "铅笔", "文字", "马赛克", "撤销", "滚动截图", "保存", "取消", "完成并复制"]).isSubset(of: names))
        if screen.frame.contains(NSEvent.mouseLocation) {
            let tool = try #require(tools.first { $0.helpText == "画框" })
            let rect = tool.convert(tool.cursorRect, to: nil)
            #expect(rect.width >= 36 && rect.height >= 36)
            let p = NSPoint(x: rect.midX, y: rect.midY)
            let global = panel.convertPoint(toScreen: p)
            let original = try #require(CGEvent(source: nil)?.location)
            defer { CGWarpMouseCursorPosition(original) }
            CGWarpMouseCursorPosition(CGPoint(x: global.x, y: NSScreen.screens[0].frame.maxY - global.y))
            let hover = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
            panel.sendEvent(hover)
            try await Task.sleep(for: .milliseconds(450))
            #expect(panel.childWindows?.contains { ($0 as? TooltipPanel)?.text == "画框" && $0.isVisible } == true)
        }
        session.model.chooseTool(.rectangle)
        try await Task.sleep(for: .milliseconds(50))
        try mouse(.leftMouseDown, 140, 100)
        try mouse(.leftMouseDragged, 250, 160)
        try mouse(.leftMouseUp, 250, 160)
        let op = try #require(session.model.history.operations.first)
        guard case let .rectangle(rect, _, _) = op else { Issue.record("缺少选区标注"); return }
        #expect(abs(rect.minX - 140*scale) <= 1 && abs(rect.minY - 100*scale) <= 1)
        session.model.chooseTool(.hand)
        try mouse(.leftMouseDown, 160, 140)
        try mouse(.leftMouseUp, 160, 140)
        #expect(selection.hasSelection && !session.model.isDrawing && session.model.tool == .hand)
        #expect(selection.hitTest(selection.convert(CGPoint(x: 160, y: 140), to: nil)) === selection)
        try mouse(.leftMouseDown, 160, 140, clicks: 2)
        try mouse(.leftMouseUp, 160, 140, clicks: 2)
        let png = try #require(clipboard.data(forType: .png))
        let image = try #require(NSBitmapImageRep(data: png))
        #expect(image.pixelsWide == Int(200*scale) && image.pixelsHigh == Int(120*scale))
        #expect(delegate.model.imageID == originalID)
        // Feed real pixel crops to the same receiver the ScreenCaptureKit loop uses.
        let long = CaptureSession(delegate: delegate, scrolling: true, clipboard: clipboard)
        long.present(frozen)
        defer { long.cancel() }
        let longRoot = try #require(long.selection)
        let longPanel = try #require(longRoot.window)
        for (type, point) in [(NSEvent.EventType.leftMouseDown, CGPoint(x: 100, y: 80)),
                              (.leftMouseDragged, CGPoint(x: 300, y: 200)), (.leftMouseUp, CGPoint(x: 300, y: 200))] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: longRoot.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: longPanel.windowNumber, context: nil,
                eventNumber: 2, clickCount: 1, pressure: 1))
            longPanel.sendEvent(event)
        }
        let outlineFrame = CGRect(x: screen.frame.minX + 100, y: screen.frame.maxY - 200, width: 200, height: 120)
        let outline = try #require(NSApp.windows.first { $0.isVisible && $0.frame == outlineFrame && $0.ignoresMouseEvents })
        #expect(outline.hasShadow == false && outline.contentView?.layer?.borderWidth == 2)
        let next = try #require(source.cropping(to: frozen.pixels(longRoot.region.offsetBy(dx: 0, dy: 40))))
        try long.receive(next)
        long.finishScroll()
        #expect(long.finished && !outline.isVisible)
        #expect(long.selection == nil)
        let longPNG = try #require(clipboard.data(forType: .png))
        #expect(NSBitmapImageRep(data: longPNG)?.pixelsHigh == Int(160*scale))
        #expect(delegate.model.imageID == originalID)
        let marked = try CaptureSession.annotatedFirstScreen(source, rect: frozen.pixels(selection.region), operations: [op])
        let bitmap = NSBitmapImageRep(cgImage: marked)
        let edge = try #require(bitmap.colorAt(x: Int(40*scale), y: Int(32*scale)))
        #expect(edge.usingColorSpace(.sRGB)!.redComponent < 0.25)
        let lower = try #require(bitmap.colorAt(x: Int(40*scale), y: Int(150*scale)))
        #expect(lower.usingColorSpace(.sRGB)!.redComponent > 0.9)
    }
}
