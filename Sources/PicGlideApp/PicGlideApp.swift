import AppKit
import SwiftUI
import Darwin
import Carbon

@main @MainActor
enum PicGlideApp {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--cli" {
            exit(AgentCommandLine.run(Array(CommandLine.arguments.dropFirst(2))))
        }
        let application = NSApplication.shared
        #if DEBUG
        if let icon = NSImage(contentsOfFile: "Resources/AppIcon.png") { application.applicationIconImage = icon }
        #endif
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let model = ViewerModel()
    private(set) var window: PicGlideWindow!
    private var shortcuts: CaptureShortcuts?
    private var capture: CaptureSession?
    private var launchedAtLogin = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        launchedAtLogin = isLoginEvent
    }

    private var isLoginEvent: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication &&
            event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == UInt32(keyAELaunchedAsLogInItem)
    }

    func startCapture(scrolling: Bool) {
        guard capture == nil, NSApp.modalWindow == nil, !model.isDrawing else { return }
        let session = CaptureSession(delegate: self, scrolling: scrolling)
        capture = session; session.begin()
    }

    func captureEnded(_ session: CaptureSession) { if capture === session { capture = nil } }

    @objc func showViewer() {
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showViewer(); return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        capture?.cancel(); shortcuts?.stop()
    }

    private var allowClose = false
    private var allowTermination = false
    private var trackingMenus: Set<ObjectIdentifier> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(menuTrackingChanged(_:)), name: name, object: nil)
        }
        window = PicGlideWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "PicGlide"; window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true; window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        window.minSize = NSSize(width: 620, height: 440)
        window.collectionBehavior = [.fullScreenPrimary]
        window.delegate = self
        window.model = model
        window.contentView = NSHostingView(rootView: ViewerView(model: model))
        window.center()
        let initialSize = window.frame.size
        window.setFrameAutosaveName("PicGlideWindow")
        model.window = window
        let background = launchedAtLogin || isLoginEvent
        if !background || model.currentURL != nil { showViewer() }
        shortcuts = CaptureShortcuts(delegate: self)
        if let screen = window.screen, window.frame.equalTo(screen.visibleFrame) {
            let area = screen.visibleFrame
            let size = NSSize(width: min(initialSize.width, area.width), height: min(initialSize.height, area.height))
            // Activation constrains saved frames to this screen; establish the restore size afterwards.
            if window.isZoomed { window.zoom(nil) }
            window.setFrame(NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                                   width: size.width, height: size.height), display: false)
        }
        if window.isVisible { window.fillScreen() }
        if model.currentURL == nil, let argument = CommandLine.arguments.dropFirst().first,
           !argument.hasPrefix("-") { model.requestOpen(URL(fileURLWithPath: argument)) }
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["PICGLIDE_DRAWING_OUTPUT"] {
            Task { await runDrawingChecks(delegate: self, output: URL(fileURLWithPath: path)) }
        } else if let path = ProcessInfo.processInfo.environment["PICGLIDE_LAYOUT_OUTPUT"] {
            Task { await runLayoutChecks(delegate: self, output: URL(fileURLWithPath: path)) }
        } else if ProcessInfo.processInfo.environment["PICGLIDE_SMOKE_OUTPUT"] != nil {
            Task { await runSmokeChecks(delegate: self) }
        }
        #endif
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        if let first = filenames.first {
            model.requestOpen(URL(fileURLWithPath: first))
            showViewer()
        }
        sender.reply(toOpenOrPrint: .success)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if allowTermination { return .terminateNow }
        guard !model.isBusy, model.pendingMosaicCount == 0 else { return .terminateCancel }
        if !model.needsLeaveConfirmation { return .terminateNow }
        Task { [weak self] in
            guard let self else { return }
            model.confirmLeaving { [weak self] in self?.allowTermination = true; NSApp.terminate(nil) }
        }
        return .terminateCancel
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if allowClose { return true }
        guard !model.isBusy, model.pendingMosaicCount == 0 else { return false }
        if !model.needsLeaveConfirmation { return true }
        model.confirmLeaving { [weak self] in
            self?.allowClose = true; sender.close()
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        allowClose = false
        // Closing a document leaves the menu bar capture service running.
        model.closeDocument()
        NSApp.setActivationPolicy(.accessory)
    }

    func windowDidResignKey(_ notification: Notification) {
        model.cancelGestureID = UUID()
        model.navigationHover = 0
    }

    func windowDidBecomeKey(_ notification: Notification) { model.revealControls() }

    @objc private func menuTrackingChanged(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu else { return }
        let id = ObjectIdentifier(menu)
        if notification.name == NSMenu.didBeginTrackingNotification { trackingMenus.insert(id) }
        else { trackingMenus.remove(id) }
        model.toolbarMenuTracking = !trackingMenus.isEmpty
        if !model.toolbarMenuTracking, let region = model.toolbarCursorRegion, let window {
            model.toolbarHovered = region.convert(region.cursorRect, to: nil).contains(window.mouseLocationOutsideOfEventStream)
        }
        model.revealControls()
    }

    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        return window.screen?.visibleFrame ?? newFrame
    }

    private func buildMenu() {
        let main = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem(); let child = NSMenu(title: title)
            item.submenu = child; main.addItem(item); return child
        }
        func item(_ menu: NSMenu, _ title: String, _ selector: Selector, _ key: String = "", shift: Bool = false) {
            let entry = NSMenuItem(title: title, action: selector, keyEquivalent: key)
            entry.target = self
            if shift { entry.keyEquivalentModifierMask = [.command, .shift] }
            menu.addItem(entry)
        }
        let app = menu("PicGlide")
        item(app, "关于 PicGlide", #selector(about))
        app.addItem(.separator())
        let hide = NSMenuItem(title: "隐藏 PicGlide", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        hide.target = NSApp; app.addItem(hide)
        let hideOthers = NSMenuItem(title: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]; hideOthers.target = NSApp; app.addItem(hideOthers)
        app.addItem(.separator())
        let quit = NSMenuItem(title: "退出 PicGlide", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp; app.addItem(quit)
        let file = menu("文件")
        item(file, "新建画布…", #selector(newCanvas), "n")
        item(file, "打开图片…", #selector(openImage), "o")
        file.addItem(.separator())
        item(file, "保存", #selector(saveImage), "s")
        item(file, "另存为…", #selector(saveCopy), "s", shift: true)
        item(file, "舍弃修改…", #selector(restoreImage))
        file.addItem(.separator())
        item(file, "关闭窗口", #selector(closeWindow), "w")
        let edit = menu("编辑")
        item(edit, "撤销", #selector(undoEdit), "z")
        item(edit, "重做", #selector(redoEdit), "z", shift: true)
        edit.addItem(.separator())
        for (title, action, key) in [("剪切", #selector(NSText.cut(_:)), "x"),
                                     ("拷贝", #selector(NSText.copy(_:)), "c"),
                                     ("粘贴", #selector(NSText.paste(_:)), "v"),
                                     ("全选", #selector(NSText.selectAll(_:)), "a")] {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
            edit.addItem(entry)
        }
        edit.addItem(.separator())
        item(edit, "显示编辑工具", #selector(toggleEdit), "e")
        let view = menu("显示")
        item(view, "适应窗口", #selector(fitImage), "0")
        item(view, "原始尺寸", #selector(actualSize), "1")
        view.addItem(.separator())
        item(view, "上一张", #selector(previousImage))
        item(view, "下一张", #selector(nextImage))
        view.addItem(.separator())
        let fullScreen = NSMenuItem(title: "进入全屏", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]; fullScreen.target = nil; view.addItem(fullScreen)
        NSApp.mainMenu = main
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undoEdit):
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView { menuItem.title = "撤销输入"; return editor.undoManager?.canUndo == true }
            menuItem.title = model.undoTitle; return model.canUndo
        case #selector(redoEdit):
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView { menuItem.title = "重做输入"; return editor.undoManager?.canRedo == true }
            menuItem.title = model.redoTitle; return model.canRedo
        case #selector(saveImage): return model.canSave
        case #selector(saveCopy): return model.canSaveCopy
        case #selector(restoreImage): return model.canRestore
        case #selector(toggleEdit):
            menuItem.title = model.isEditing ? "收起编辑工具" : "展开编辑工具"
            menuItem.state = model.isEditing ? .on : .off
            return model.canToggleEditing
        case #selector(fitImage), #selector(actualSize): return model.frame != nil && !model.isBusy
        case #selector(previousImage): return model.index > 0 && model.canNavigate
        case #selector(nextImage): return model.index + 1 < model.files.count && model.canNavigate
        default: return !model.isBusy
        }
    }

    @objc func openImage() { model.openPanel() }
    @objc func newCanvas() { model.newCanvasPanel() }
    @objc func saveImage() { model.save() }
    @objc func saveCopy() { model.save(asCopy: true) }
    @objc func restoreImage() { model.restoreEdits() }
    @objc func undoEdit() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView { editor.undoManager?.undo() }
        else { model.undo() }
    }
    @objc func redoEdit() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView { editor.undoManager?.redo() }
        else { model.redo() }
    }
    @objc func toggleEdit() { model.toggleEditing() }
    @objc func fitImage() { model.setZoom(actualSize: false) }
    @objc func actualSize() { model.setZoom(actualSize: true) }
    @objc func previousImage() { model.navigate(-1) }
    @objc func nextImage() { model.navigate(1) }
    @objc func closeWindow() { window.performClose(nil) }
    @objc func about() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "PicGlide",
            .applicationVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版",
            .version: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
            .credits: NSAttributedString(string: "轻量看图，随手标注。\nWebP 编码：libwebp（BSD-3-Clause）")
        ])
    }
}

@MainActor
final class PicGlideWindow: NSWindow {
    weak var model: ViewerModel?
    private var restoreFrame: NSRect?
    private weak var tooltipRegion: CursorRegionView?
    private var tooltipTask: Task<Void, Never>?
    private(set) var tooltipPanel: TooltipPanel?

    func hideTooltip() {
        tooltipTask?.cancel(); tooltipTask = nil; tooltipRegion = nil
        tooltipPanel?.orderOut(nil)
    }

    func refreshTooltip() {
        if tooltipRegion != nil { updateTooltip(at: mouseLocationOutsideOfEventStream) }
    }

    private func updateTooltip(at point: NSPoint) {
        guard isKeyWindow, NSApp.modalWindow == nil, model?.isDrawing != true,
              let contentView, let region = CursorRegionView.region(at: point, in: contentView),
              !region.tooltipText.isEmpty else { hideTooltip(); return }
        if tooltipRegion === region {
            if tooltipPanel?.isVisible == true { tooltipPanel?.show(for: region) }
            return
        }
        hideTooltip(); tooltipRegion = region
        tooltipTask = Task { [weak self, weak region] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, let region, isKeyWindow, NSApp.modalWindow == nil,
                  tooltipRegion === region, region.window === self,
                  region.convert(region.cursorRect, to: nil).contains(mouseLocationOutsideOfEventStream) else { return }
            let panel = tooltipPanel ?? TooltipPanel()
            tooltipPanel = panel; panel.show(for: region)
        }
    }

    override func resignKey() { hideTooltip(); super.resignKey() }
    override func orderOut(_ sender: Any?) { hideTooltip(); super.orderOut(sender) }
    override func close() { hideTooltip(); super.close() }

    func fillScreen() {
        guard !styleMask.contains(.fullScreen), let screen else { return }
        let target = screen.visibleFrame
        guard !frame.equalTo(target) else { return }
        restoreFrame = frame
        if isZoomed {
            setFrame(target, display: true)
        } else {
            zoom(nil)
        }
    }

    func toggleScreenFill() {
        guard !styleMask.contains(.fullScreen), let screen else { return }
        if !frame.equalTo(screen.visibleFrame) { fillScreen(); return }
        zoom(nil)
        // AppKit can restore a stale autosaved frame or the old display's frame.
        if let restoreFrame, !frame.equalTo(restoreFrame) { setFrame(restoreFrame, display: true) }
    }

    func isHeaderLocation(_ point: NSPoint) -> Bool {
        guard let contentView else { return false }
        let content = contentView.convert(contentView.bounds, to: nil)
        let header = NSRect(x: content.minX, y: content.maxY - 40, width: content.width, height: 40)
        guard header.contains(point) else { return false }
        if CursorRegionView.regions(in: contentView).contains(where: {
            !$0.helpText.isEmpty && $0.convert($0.cursorRect, to: nil).contains(point)
        }) { return false }
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            if let button = standardWindowButton(type), !button.isHidden,
               button.convert(button.bounds, to: nil).insetBy(dx: -3, dy: -3).contains(point) { return false }
        }
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .scrollWheel, .keyDown:
            hideTooltip()
        default: break
        }
        if event.type == .leftMouseDown {
            let point = event.locationInWindow
            if isHeaderLocation(point) {
                if event.clickCount.isMultiple(of: 2) { toggleScreenFill(); return }
                if !styleMask.contains(.fullScreen) { performDrag(with: event); return }
            }
            if let model, !model.isBusy, let canvas = model.canvas, let editor = canvas.textEditor, let contentView {
                let canvasPoint = canvas.convert(point, from: nil)
                // Finish before AppKit can consume a click in the workspace to end input-method composition.
                if canvasPoint.y >= canvas.bounds.minY, !editor.frame.contains(canvasPoint),
                   contentView.convert(contentView.bounds, to: nil).contains(point),
                   CursorRegionView.region(at: point, in: contentView) == nil {
                    model.finishTextAtBlankClick()
                    return
                }
            }
        }
        super.sendEvent(event)
        switch event.type {
        case .mouseMoved, .leftMouseUp:
            model?.canvas?.trackPointer(at: event.locationInWindow)
            model?.canvas?.updateNavigationHover(at: event.locationInWindow)
            updateCursor(at: event.locationInWindow)
            if event.type == .mouseMoved { updateTooltip(at: event.locationInWindow) }
        case .cursorUpdate, .mouseEntered, .mouseExited:
            model?.canvas?.trackPointer(at: mouseLocationOutsideOfEventStream)
            model?.canvas?.updateNavigationHover(at: mouseLocationOutsideOfEventStream)
            updateCursor(at: mouseLocationOutsideOfEventStream)
            updateTooltip(at: mouseLocationOutsideOfEventStream)
        case .leftMouseDragged:
            if model?.canvas?.canvasCursor === NSCursor.closedHand { NSCursor.closedHand.set() }
        default: break
        }
    }

    private func updateCursor(at point: NSPoint) {
        guard isKeyWindow, let canvas = model?.canvas else { return }
        if canvas.hasActiveGesture, canvas.canvasCursor === NSCursor.closedHand {
            NSCursor.closedHand.set()
            return
        }
        if let contentView, let cursor = CursorRegionView.cursor(at: point, in: contentView) {
            // SwiftUI hosting views can replace cursor rects registered by their transparent backgrounds.
            cursor.set()
        } else if canvas.convert(canvas.visibleRect.intersection(canvas.bounds), to: nil).contains(point) {
            canvas.canvasCursor.set()
        }
    }
}
