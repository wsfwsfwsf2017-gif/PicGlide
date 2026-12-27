import AppKit
import SwiftUI
import Testing
import PicGlideCore
@testable import PicGlideApp

extension WindowInteractionTests {
    @MainActor @Test func editorFileNameCopy() async throws {
        try await checkFileNameCopy()
    }

    @MainActor @Test func editorToolbarAndTextPreview() async throws {
        try await checkToolbarAndTextPreview()
    }
}

@MainActor private func checkFileNameCopy() async throws {
    _ = NSApplication.shared
    let clipboard = NSPasteboard.withUniqueName()
    defer { clipboard.releaseGlobally() }
    let name = String(repeating: "图片浏览与标注验证-", count: 4) + "设计定稿.png"
    var closed = false
    let root = NSHostingView(rootView: FileNameDetails(name: name, pasteboard: clipboard) { closed = true })
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize), styleMask: .borderless,
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.alphaValue = 0; window.ignoresMouseEvents = true
    window.contentView = root
    window.orderBack(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(40))
    let enter = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    #expect(window.performKeyEquivalent(with: enter))
    #expect(closed)
    #expect(clipboard.string(forType: .string) == name)
}

@MainActor @Test func editorPaletteRejectsInvalidPrefixes() throws {
    _ = NSApplication.shared
    let original = NSColor(srgbRed: 0.4, green: 0.2, blue: 0.8, alpha: 0.6)
    var result = original
    let picker = ColorPaletteController(color: original) { result = $0 }
    for (index, invalid, initial) in [(0, "256", "102"), (3, "101", "60")] {
        let field = picker.numberFields[index]
        func type(_ value: String) {
            field.stringValue = value
            picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        for paste in [false, true] {
            picker.controlTextDidBeginEditing(Notification(name: NSControl.textDidBeginEditingNotification, object: field))
            if paste { type(invalid) }
            else { for count in 1...invalid.count { type(String(invalid.prefix(count))) } }
            #expect(result == original)
            #expect(field.stringValue == invalid)
            #expect(picker.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
            #expect(picker.rangeHint.stringValue == (index == 3 ? "透明度 0–100%" : "RGB 0–255"))
            #expect(field.stringValue == initial)
            type("20")
            #expect(result != original)
            #expect(picker.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))))
            #expect(result == original && field.stringValue == initial)
        }
    }
}

@MainActor private func checkToolbarAndTextPreview() async throws {
    _ = NSApplication.shared
    let delegate = AppDelegate()
    let model = delegate.model
    let size = try CanvasSize(width: 1000, height: 700)
    model.useUntitledImage(RenderedImage(image: try size.makeImage(), bounds: size.bounds))
    let name = "图片浏览与标注验证-长文件名布局测试-设计定稿.png"
    model.currentURL = URL(fileURLWithPath: "/tmp").appendingPathComponent(name)
    model.files = [try #require(model.currentURL), URL(fileURLWithPath: "/tmp/example.png")]
    let window = PicGlideWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.model = model
    model.window = window
    let root = NSHostingView(rootView: ViewerView(model: model))
    window.contentView = root
    defer { model.closeDocument(); window.close() }
    let snapshots = ProcessInfo.processInfo.environment["PICGLIDE_EDITOR_SNAPSHOTS"]
    func capture(_ label: String) throws {
        guard let snapshots else { return }
        let bitmap = try #require(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: snapshots).appendingPathComponent(label + ".png"))
    }
    for (width, height) in [(620, 440), (1100, 760)] {
        window.setFrame(NSRect(x: 0, y: 0, width: width, height: height), display: true)
        window.orderBack(nil)
        for dark in [false, true] {
            let prefix = "\(width)-\(dark ? "dark" : "light")"
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            var centers: [CGFloat] = []
            for tool in EditTool.allCases {
                model.chooseTool(tool)
                try await Task.sleep(for: .milliseconds(40))
                root.layoutSubtreeIfNeeded()
                let regions = CursorRegionView.regions(in: root)
                let title = try #require(regions.first { $0.helpText == name })
                let position = title.convert(title.cursorRect, to: nil)
                #expect(title.cursor === NSCursor.pointingHand && title.tooltipText == name)
                #expect(!window.isHeaderLocation(CGPoint(x: position.midX, y: position.midY)))
                #expect(window.isHeaderLocation(CGPoint(x: 80, y: height - 15)))
                let bar = try #require(model.toolbarCursorRegion)
                let bounds = bar.convert(bar.cursorRect, to: nil)
                #expect(bounds.height == 48 && bounds.minX >= 0 && bounds.maxX <= CGFloat(width))
                let buttons = regions.filter { !$0.helpText.isEmpty && $0.convert($0.cursorRect, to: nil).intersects(bounds) }
                let positions = buttons.map { $0.convert($0.cursorRect, to: nil).midX }.sorted()
                #expect(positions.count == 12)
                if centers.isEmpty { centers = positions }
                #expect(positions == centers)
                if tool == .hand || tool == .crop {
                    for hint in ["当前工具无需颜色", "当前工具无需参数"] {
                        let disabled = try #require(buttons.first { $0.tooltipText == hint })
                        #expect(disabled.cursor === NSCursor.arrow)
                    }
                }
                if tool == .hand || tool == .pencil { try capture(prefix + "-" + tool.rawValue) }
            }
            let canvas = try #require(model.canvas)
            model.setZoom(actualSize: false); canvas.update()
            model.chooseTool(.crop)
            for crop in [CGRect(x: 0, y: 0, width: 180, height: 150),
                         CGRect(x: 0, y: 550, width: 180, height: 150), size.bounds] {
                model.pendingCrop = crop
                canvas.updateCropControls()
                let controls = try #require(canvas.cropControls)
                let toolbar = try #require(model.toolbarCursorRegion)
                #expect(!controls.isHidden && canvas.bounds.contains(controls.frame))
                #expect(!canvas.convert(toolbar.cursorRect, from: toolbar).intersects(controls.frame))
                for handle in CropAdjustment.allCases where handle != .move {
                    let point = canvas.viewport.viewPoint(from: handle.point(in: crop))
                    #expect(!controls.frame.insetBy(dx: -7, dy: -7).contains(point))
                }
                #expect(!model.isDirty && model.needsLeaveConfirmation)
                for selector in [#selector(AppDelegate.saveImage), #selector(AppDelegate.saveCopy),
                                 #selector(AppDelegate.undoEdit), #selector(AppDelegate.redoEdit),
                                 #selector(AppDelegate.toggleEdit), #selector(AppDelegate.nextImage)] {
                    #expect(!delegate.validateMenuItem(NSMenuItem(title: "", action: selector, keyEquivalent: "")))
                }
            }
            try await Task.sleep(for: .milliseconds(40))
            try capture(prefix + "-crop")
            model.cancelCrop()
            #expect(!model.needsLeaveConfirmation)
            model.chooseTool(.text)
            model.beginText(at: CGPoint(x: 230, y: 230))
            let editor = try #require(canvas.textEditor)
            editor.input.insertText("图片标注 PicGlide", replacementRange: NSRange(location: NSNotFound, length: 0))
            let red = Ink(red: 1, green: 0, blue: 0, alpha: 0.5)
            model.changeTextStyle(fontSize: 48, ink: red)
            try await Task.sleep(for: .milliseconds(40))
            root.layoutSubtreeIfNeeded()
            #expect(editor.input.textColor?.usingColorSpace(.sRGB)?.alphaComponent == 0.5)
            try capture(prefix + "-text")
            model.changeTextStyle(fontSize: 8)
            let preview = try #require(editor.preview?.annotations[editor.id])
            #expect(preview.ink == red)
            model.changeTextStyle(fontSize: 48, ink: Ink(red: 1, green: 1, blue: 1))
            #expect(editor.preview?.annotations[editor.id] != nil)
            model.cancelTextDraft()
        }
    }
    let canvas = try #require(model.canvas)
    model.beginText(at: CGPoint(x: 999, y: 699))
    let editor = try #require(canvas.textEditor)
    editor.input.setMarkedText("中文", selectedRange: NSRange(location: 2, length: 0),
                               replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(editor.input.hasMarkedText())
    #expect(canvas.visibleRect.contains(editor.frame))
    let preview = try #require(editor.preview?.annotations[editor.id])
    model.finishTextAtBlankClick()
    #expect(model.textOverlay.annotations[editor.id]?.content == "中文")
    #expect(model.textOverlay.annotations[editor.id]?.patch.bounds == preview.patch.bounds)
    #expect(model.textDraft == nil && model.tool == .text)
}
