import AppKit
import Testing
import PicGlideCore
@testable import PicGlideApp

@MainActor
private final class ScrollFixture {
    var firstFrame: CGImage?
    var frame: CGImage?
    var requests = 0
    func read() throws -> CGImage {
        requests += 1
        if requests == 1, let firstFrame { return firstFrame }
        guard let frame else { throw PicGlideError.invalidImage }
        return frame
    }
}

@MainActor
private func waitUntil(line: Int = #line, _ ready: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !ready() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    try #require(ready(), "等待第 \(line) 行检查项超时")
}

@MainActor
private func captureWindowImage(_ view: NSView, _ name: String) throws {
    guard let folder = ProcessInfo.processInfo.environment["PICGLIDE_CAPTURE_OUTPUT"] else { return }
    view.layoutSubtreeIfNeeded()
    let snapshot = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: snapshot)
    let png = try #require(snapshot.representation(using: .png, properties: [:]))
    try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
}

@MainActor
private func key(_ code: UInt16, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) throws -> NSEvent {
    let text = code == 1 ? "s" : code == 36 ? "\r" : "\u{1b}"
    return try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
}

// These tests share AppKit's key window and pointer, including across suspension points.
@Suite(.serialized)
struct WindowInteractionTests {
    @MainActor @Test func captureSelectionAndClipboard() async throws {
        try await checkCaptureSelectionAndClipboard()
    }
}

@MainActor private func checkCaptureSelectionAndClipboard() async throws {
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
        session.model.canvas?.update()
        try mouse(.leftMouseDown, 160, 140)
        try mouse(.leftMouseUp, 160, 140)
        #expect(selection.hasSelection && !session.model.isDrawing && session.model.tool == .hand)
        #expect(selection.hitTest(selection.convert(CGPoint(x: 160, y: 140), to: nil)) === selection)
        let before = clipboard.changeCount
        let toolBar = try #require(selection.subviews.last)
        try await waitUntil {
            !CursorRegionView.regions(in: toolBar).contains { $0.helpText == "工具参数" }
                && toolBar.frame.size == toolBar.fittingSize
        }
        let originalFrame = toolBar.frame
        session.model.pendingMosaicCount = 1
        try await waitUntil { CursorRegionView.regions(in: selection).filter { $0.helpText == "马赛克处理中" }.count == 3 }
        try #require(session.outputBlockReason == "马赛克处理中")
        let pending = CursorRegionView.regions(in: selection).filter { $0.helpText == "马赛克处理中" }
        #expect(pending.count == 3 && pending.allSatisfy { $0.cursor == .arrow })
        #expect(toolBar.frame == originalFrame)
        try captureWindowImage(toolBar, "capture-processing")
        session.startScrolling()
        #expect(try session.handleKey(key(1, modifiers: .command, in: panel)))
        #expect(try session.handleKey(key(36, in: panel)))
        try mouse(.leftMouseDown, 160, 140, clicks: 2)
        #expect(clipboard.changeCount == before && panel.isVisible)
        session.model.pendingMosaicCount = 0
        try mouse(.leftMouseDown, 160, 140, clicks: 2)
        try mouse(.leftMouseUp, 160, 140, clicks: 2)
        let png = try #require(clipboard.data(forType: .png))
        let image = try #require(NSBitmapImageRep(data: png))
        #expect(image.pixelsWide == Int(200*scale) && image.pixelsHigh == Int(120*scale))
        #expect(delegate.model.imageID == originalID)
        // Exercise the live frame loop without capturing the user's screen or touching the system clipboard.
        let frames = ScrollFixture()
        func beginScroll(region: CGRect = CGRect(x: 100, y: 80, width: 200, height: 120)) throws -> CaptureSession {
            let long = CaptureSession(delegate: delegate, scrolling: true, clipboard: clipboard) { _, _, _ in
                { try frames.read() }
            }
            long.present(frozen)
            let longRoot = try #require(long.selection)
            let longPanel = try #require(longRoot.window)
            let end = CGPoint(x: region.maxX, y: region.maxY)
            for (type, point) in [(NSEvent.EventType.leftMouseDown, region.origin),
                                  (.leftMouseDragged, end), (.leftMouseUp, end)] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: longRoot.convert(point, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: longPanel.windowNumber, context: nil,
                    eventNumber: 2, clickCount: 1, pressure: 1))
                longPanel.sendEvent(event)
            }
            return long
        }
        let long = try beginScroll()
        defer { long.cancel() }
        let longRoot = try #require(long.selection)
        let outlineFrame = CGRect(x: screen.frame.minX + 100, y: screen.frame.maxY - 200, width: 200, height: 120)
        let outline = try #require(NSApp.windows.first { $0.isVisible && $0.frame == outlineFrame && $0.ignoresMouseEvents })
        #expect(outline.hasShadow == false && outline.contentView?.layer?.borderWidth == 2)
        let next = try #require(source.cropping(to: frozen.pixels(longRoot.region.offsetBy(dx: 0, dy: 40))))
        let first = try #require(source.cropping(to: frozen.pixels(longRoot.region)))
        frames.firstFrame = first
        frames.frame = next
        long.finishScroll()
        try await waitUntil { long.finished }
        #expect(frames.requests >= 3)
        #expect(long.finished && !outline.isVisible)
        #expect(long.selection == nil)
        let longPNG = try #require(clipboard.data(forType: .png))
        #expect(NSBitmapImageRep(data: longPNG)?.pixelsHigh == Int(160*scale))
        #expect(delegate.model.imageID == originalID)
        let unchangedBoard = clipboard.changeCount
        let mismatch = try #require(source.cropping(to: frozen.pixels(longRoot.region.offsetBy(dx: 0, dy: 160))))
        frames.frame = mismatch
        let recover = try beginScroll()
        defer { recover.cancel() }
        recover.finishScroll()
        try await waitUntil { recover.phase == .misaligned }
        let controls = try #require(recover.controls)
        let controlView = try #require(controls.contentView)
        #expect(try recover.handleKey(key(36, in: controls)))
        #expect(clipboard.changeCount == unchangedBoard && recover.selection != nil)
        try await Task.sleep(for: .milliseconds(30))
        try captureWindowImage(controlView, "scroll-misaligned")
        frames.frame = first
        try await waitUntil { recover.phase == .collecting }
        try await Task.sleep(for: .milliseconds(30))
        let arrow = try #require(CursorRegionView.regions(in: controlView).first { $0.helpText == "预览长图" })
        #expect(arrow.cursorRect.width >= 24 && arrow.cursorRect.height >= 24)
        try captureWindowImage(controlView, "scroll-controls")
        recover.finishScroll(copyImmediately: false)
        try await waitUntil { recover.finished }
        #expect(clipboard.changeCount == unchangedBoard && recover.thumbnail != nil)
        recover.cancel()
        let portrait = CGRect(x: 180, y: 80, width: 60, height: 240)
        frames.frame = try #require(source.cropping(to: frozen.pixels(portrait)))
        let preview = try beginScroll(region: portrait)
        defer { preview.cancel() }
        preview.finishScroll(copyImmediately: false)
        try await waitUntil { preview.finished }
        let previewView = try #require(preview.controls?.contentView)
        try await Task.sleep(for: .milliseconds(50))
        try captureWindowImage(previewView, "scroll-preview")
        #expect(clipboard.changeCount == unchangedBoard)
        preview.cancel()
        let blank = try #require(source.cropping(to: frozen.pixels(longRoot.region.offsetBy(dx: 210, dy: 0))))
        frames.frame = blank
        let partialCopy = try beginScroll()
        defer { partialCopy.cancel() }
        try await waitUntil { partialCopy.phase == .misaligned }
        #expect(clipboard.changeCount == unchangedBoard)
        partialCopy.finishScroll()
        let kept = try #require(clipboard.data(forType: .png))
        #expect(NSBitmapImageRep(data: kept)?.pixelsHigh == Int(120*scale))
        let beforeCancel = clipboard.changeCount
        for automatic in [false, true] {
            let cancelled = try beginScroll()
            defer { cancelled.cancel() }
            if automatic { cancelled.toggleAuto { true } }
            #expect(cancelled.automatic == automatic)
            let owner = try #require(cancelled.controls)
            #expect(try cancelled.handleKey(key(53, in: owner)))
            #expect(!cancelled.automatic && cancelled.selection == nil && !owner.isVisible)
        }
        let settling = try beginScroll()
        settling.finishScroll()
        settling.cancel()
        try await Task.sleep(for: .milliseconds(150))
        #expect(clipboard.changeCount == beforeCancel && settling.selection == nil)
        frames.frame = nil
        let stopped = try beginScroll()
        defer { stopped.cancel() }
        try await waitUntil { stopped.phase == .interrupted }
        stopped.toggleAuto()
        #expect(!stopped.automatic && stopped.phase == .interrupted)
        #expect(clipboard.changeCount == beforeCancel)
        stopped.finishScroll()
        let partial = try #require(clipboard.data(forType: .png))
        #expect(NSBitmapImageRep(data: partial)?.pixelsHigh == Int(120*scale))
        let marked = try CaptureSession.annotatedFirstScreen(source, rect: frozen.pixels(selection.region), operations: [op])
        let bitmap = NSBitmapImageRep(cgImage: marked)
        let edge = try #require(bitmap.colorAt(x: Int(40*scale), y: Int(32*scale)))
        #expect(edge.usingColorSpace(.sRGB)!.redComponent < 0.25)
        let lower = try #require(bitmap.colorAt(x: Int(40*scale), y: Int(150*scale)))
        #expect(lower.usingColorSpace(.sRGB)!.redComponent > 0.9)
    }
}

@MainActor @Test func capturePermissionMenuUpdatesWhenAccessChanges() {
    let item = NSMenuItem()
    let menu = NSMenu()
    menu.addItem(item)
    for trusted in [true, false, true] {
        CaptureShortcuts.updateAccessItem(item, trusted: trusted)
        #expect(item.isHidden == trusted)
        #expect(item.title.contains("自动滚动") && item.action != nil && menu.items.count == 1)
    }
}

@MainActor @Test func scrollControlsAvoidSelection() {
    let screen = CGRect(x: -1440, y: -180, width: 1440, height: 900)
    let panel = CGSize(width: 224, height: 200)
    for region in [CGRect(x: -1400, y: -120, width: 440, height: 800),
                   CGRect(x: -500, y: -120, width: 440, height: 800),
                   CGRect(x: -1400, y: 400, width: 1370, height: 300),
                   CGRect(x: -1400, y: -120, width: 1370, height: 300)] {
        let frame = CaptureSession.controlsFrame(around: region, in: screen, size: panel)
        #expect(screen.contains(frame) && !frame.intersects(region))
    }
}
