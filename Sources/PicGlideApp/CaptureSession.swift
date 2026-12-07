import AppKit
import SwiftUI
@preconcurrency import ScreenCaptureKit
import PicGlideCore
import UniformTypeIdentifiers

private final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    private let tips = WindowTooltips()

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .mouseMoved, .mouseEntered, .cursorUpdate:
            tips.update(in: self, at: event.locationInWindow)
        case .mouseExited, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel, .keyDown:
            tips.hide()
        default: break
        }
        super.sendEvent(event)
    }

    override func resignKey() { tips.hide(); super.resignKey() }
    override func orderOut(_ sender: Any?) { tips.hide(); super.orderOut(sender) }
}

@MainActor @Observable
final class CaptureSession {
    let scrollOnSelection: Bool
    let model = ViewerModel()
    unowned let delegate: AppDelegate
    private(set) var selection: CaptureSelection?
    private let clipboard: NSPasteboard
    private var panel: NSPanel?
    private var controls: NSPanel?
    private var scrollOutline: NSPanel?
    private var keys: Any?
    private var work: Task<Void, Never>?
    private var stitcher: ScrollStitcher?
    private var screen: CaptureScreen?
    private var output: CGImage?
    private(set) var thumbnail: NSImage?
    private(set) var message = ""
    private(set) var automatic = false
    private(set) var finished = false
    private var active = true
    private var actionInProgress = false

    init(delegate: AppDelegate, scrolling: Bool, clipboard: NSPasteboard = .general) {
        self.delegate = delegate; scrollOnSelection = scrolling; self.clipboard = clipboard
    }

    func begin() {
        work = Task { [self] in
            do {
                let frozen = try await CaptureScreen.freeze()
                guard active else { return }
                present(frozen)
            } catch {
                guard active else { return }
                cancel()
                let failure = error as NSError
                guard failure.domain == SCStreamErrorDomain, failure.code == SCStreamError.userDeclined.rawValue else {
                    delegate.model.showError(error); return
                }
                let alert = NSAlert(); alert.messageText = "macOS 未允许这次截图"
                alert.informativeText = "请检查「屏幕与系统音频录制」。如果 PicGlide 的开关已打开，近期又更新过应用，可移除旧条目，重新添加「应用程序」里的 PicGlide，然后退出并重新打开。"
                alert.addButton(withTitle: "打开系统设置"); alert.addButton(withTitle: "取消")
                if alert.runModal() == .alertFirstButtonReturn,
                   let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    func present(_ frozen: CaptureScreen) {
        screen = frozen
        model.useUntitledImage(RenderedImage(image: frozen.source, bounds: frozen.pixels(frozen.bounds)))
        let root = CaptureSelection(screen: frozen, session: self, model: model)
        selection = root
        let window = makePanel(frozen.screen.frame)
        window.contentView = root
        // Override AppKit's normal visible-frame constraint (menu bar and Dock are selectable).
        window.setFrame(frozen.screen.frame, display: false)
        panel = window; window.makeKeyAndOrderFront(nil); window.makeFirstResponder(root)
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event) == true ? nil : event
        }
    }

    private func makePanel(_ rect: CGRect) -> NSPanel {
        let p = CapturePanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        p.isFloatingPanel = true; p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.acceptsMouseMovedEvents = true; p.isOpaque = false; p.backgroundColor = .clear
        return p
    }

    private func handleKey(_ e: NSEvent) -> Bool {
        guard !actionInProgress, NSApp.modalWindow == nil,
              let w = e.window, w === panel || w === controls else { return false }
        let input = w.firstResponder is NSTextView
        if e.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) {
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "s": saveResult(); return true
            case "z" where !input:
                if e.modifierFlags.contains(.shift) { if model.canRedo { model.redo() } }
                else if model.canUndo { model.undo() }
                return true
            case "w": cancel(); return true
            case "n", "o", "e", "0", "1": return true
            default: return false
            }
        }
        if e.keyCode == 53 {
            if model.textDraft != nil || model.isDrawing || model.pendingMosaicCount > 0 {
                if input { return false }
                model.canvas?.keyDown(with: e)
            } else { cancel() }
            return true
        }
        if !input && (e.keyCode == 36 || e.keyCode == 76) {
            if stitcher != nil && !finished { finishScroll() }
            else if selection?.hasSelection == true { copyResult() }
            return true
        }
        return false
    }

    func cancel() {
        delegate.shortcuts?.disableScrollEscape()
        active = false; automatic = false
        work?.cancel(); work = nil
        if let keys { NSEvent.removeMonitor(keys); self.keys = nil }
        scrollOutline?.orderOut(nil); scrollOutline = nil
        controls?.orderOut(nil); controls?.contentView = nil; controls = nil
        panel?.orderOut(nil); panel?.contentView = nil; panel = nil
        model.canvas?.cancelPendingMosaics()
        selection = nil; thumbnail = nil; output = nil; stitcher = nil; screen = nil
        delegate.captureEnded(self)
    }

    private func resultImage() throws -> CGImage? {
        if let output { return output }
        guard stitcher == nil, let screen, let selection, selection.hasSelection,
              !model.isDrawing, model.pendingMosaicCount == 0, model.finishTextDraft() else { return nil }
        let rect = screen.pixels(selection.region)
        guard let region = screen.source.cropping(to: rect) else { throw PicGlideError.invalidImage }
        return try ImageRenderer.render(source: region, originalBounds: rect, operations: model.history.operations).image
    }

    func copyResult() {
        do {
            guard let image = try resultImage() else { return }
            let png = try ImageCodec.encode(image, format: .png)
            clipboard.clearContents()
            guard clipboard.setData(png, forType: .png) else { throw PicGlideError.encodingFailed }
            cancel()
        } catch { model.showError(error) }
    }

    func saveResult() {
        do {
            guard !actionInProgress, let image = try resultImage() else { return }
            actionInProgress = true; defer { actionInProgress = false }
            let dialog = NSSavePanel()
            dialog.allowedContentTypes = [.png]; dialog.nameFieldStringValue = finished ? "滚动截图.png" : "截图.png"
            let owner = controls ?? panel
            owner?.orderOut(nil)
            defer { if active { owner?.makeKeyAndOrderFront(nil) } }
            guard dialog.runModal() == .OK, let url = dialog.url else { return }
            try ImageFiles.save(image: image, format: .png, to: url)
            cancel()
        } catch { model.showError(error) }
    }

    func startScrolling() {
        guard !actionInProgress, stitcher == nil, let screen, let selection, !model.isDrawing,
              model.pendingMosaicCount == 0, model.finishTextDraft() else { return }
        let local = selection.region
        let rect = screen.pixels(local)
        guard rect.height >= 16, rect.width >= 8, rect.width * rect.height <= CGFloat(ScrollStitcher.pixelLimit),
              let first = screen.source.cropping(to: rect) else {
            message = "请选取更适合滚动的区域（至少 8 × 16 像素，最多 4000 万像素）。"
            showNotice(message); return
        }
        do {
            stitcher = try ScrollStitcher(first: first)
            refreshThumbnail(first)
        } catch { model.showError(error); return }
        panel?.orderOut(nil)
        message = "在选区内向下滚动"
        let frame = screen.screen.frame
        let outlineFrame = CGRect(x: frame.minX + local.minX, y: frame.maxY - local.maxY,
                                  width: local.width, height: local.height)
        let outline = makePanel(outlineFrame)
        outline.setFrame(outlineFrame, display: false)
        outline.ignoresMouseEvents = true
        outline.hasShadow = false
        let border = NSView(frame: CGRect(origin: .zero, size: local.size))
        border.wantsLayer = true
        border.layer?.borderWidth = 2
        border.layer?.borderColor = NSColor.systemBlue.cgColor
        outline.contentView = border
        scrollOutline = outline; outline.orderFrontRegardless()

        let width = min(224, frame.width)
        let inset = ScrollControls.previewInset
        let previewHeight = min(150, ceil((width - 2 * inset) * rect.height / rect.width))
        let size = CGSize(width: width, height: previewHeight + 2 * inset + ScrollControls.footerHeight)
        let right = frame.minX + local.maxX + 8
        let left = frame.minX + local.minX - size.width - 8
        let x = right + size.width <= frame.maxX ? right : max(frame.minX, left)
        let y = min(frame.maxY-size.height, max(frame.minY, frame.maxY-local.minY-size.height))
        let p = makePanel(CGRect(origin: CGPoint(x: x, y: y), size: size))
        p.contentView = NSHostingView(rootView: ScrollControls(session: self, previewHeight: previewHeight))
        controls = p; p.orderFrontRegardless()
        if first.height >= ScrollStitcher.pixelLimit / first.width { finishScroll(copyImmediately: false); return }
        if let shortcuts = delegate.shortcuts, !shortcuts.enableScrollEscape(for: self) {
            message = "Esc 不可用，点 × 可取消"
        }
        let ids = Set([p.windowNumber, outline.windowNumber, panel?.windowNumber ?? -1])
        work = Task { [self] in
            do {
                try Task.checkCancellation()
                let (filter, config) = try await screen.scrollSource(region: local, excluding: ids)
                let center = CGPoint(x: local.midX, y: local.midY)
                let target = screen.window(at: center)
                let hitPoint = CGPoint(x: screen.screen.frame.minX + center.x, y: screen.screen.frame.maxY - center.y)
                while !Task.isCancelled && active && !finished {
                    let frame = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    try Task.checkCancellation()
                    guard active, !finished else { return }
                    try receive(frame)
                    guard !finished else { return }
                    if automatic {
                        var hit = NSWindow.windowNumber(at: hitPoint, belowWindowWithWindowNumber: 0)
                        if hit == outline.windowNumber {
                            hit = NSWindow.windowNumber(at: hitPoint, belowWindowWithWindowNumber: hit)
                        }
                        guard let target, hit == Int(target.windowID),
                              let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                            wheelCount: 1, wheel1: -Int32(max(1, min(120, local.height/5))), wheel2: 0, wheel3: 0)
                        else { automatic = false; message = "请手动滚动"; continue }
                        event.location = CGPoint(x: screen.quartzBounds.minX + center.x, y: screen.quartzBounds.minY + center.y)
                        event.post(tap: .cghidEventTap)
                    }
                    try await Task.sleep(for: .milliseconds(180))
                }
            } catch is CancellationError {} catch {
                guard active, !finished else { return }
                automatic = false; message = "采集已停止，可保留已截内容。\(error.localizedDescription)"
            }
        }
    }

    private var unchanged = 0

    func receive(_ frame: CGImage) throws {
        let step = try stitcher?.append(frame)
        switch step {
        case .appended:
            unchanged = 0; message = "已拼接 \(stitcher?.height ?? 0) px"
            refreshThumbnail(frame)
        case .limit: finishScroll(copyImmediately: false); return
        case .mismatch:
            automatic = false; unchanged = 0; message = "请稍微向上回滚，重新对齐"
        case .duplicate:
            if automatic {
                unchanged += 1
                if unchanged >= 5 { automatic = false; message = "滚动已停止，可结束并复制" }
            } else { unchanged = 0 }
        case nil: return
        }
    }

    func toggleAuto() {
        if !automatic && !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            message = "自动滚动需辅助功能权限，仍可手动滚动"; return
        }
        automatic.toggle()
        message = automatic ? "正在自动向下滚动" : "在选区内向下滚动"
    }

    private func refreshThumbnail(_ viewport: CGImage) {
        thumbnail = NSImage(cgImage: viewport, size: CGSize(width: viewport.width, height: viewport.height))
    }

    func finishScroll(copyImmediately: Bool = true) {
        guard !finished, let stitcher, let screen, let selection else { return }
        automatic = false
        do {
            let raw = try stitcher.image()
            let rect = screen.pixels(selection.region)
            // Render only the first viewport with its original coordinate origin.
            // This also clips strokes that crossed the selection edge.
            output = try Self.annotatedFirstScreen(raw, rect: rect, operations: model.history.operations)
            delegate.shortcuts?.disableScrollEscape()
            finished = true; work?.cancel(); self.stitcher = nil
            scrollOutline?.orderOut(nil); scrollOutline = nil
            if copyImmediately {
                copyResult()
                if !active { return }
            }
            if let output {
                thumbnail = NSImage(cgImage: output, size: CGSize(width: output.width, height: output.height))
                message = "\(output.width) × \(output.height) px"
            }
            if let controls {
                let area = screen.screen.visibleFrame
                let size = CGSize(width: min(520, area.width), height: min(680, area.height * 0.8))
                controls.setFrame(CGRect(x: area.midX - size.width/2, y: area.midY - size.height/2,
                                         width: size.width, height: size.height), display: true)
                controls.makeKeyAndOrderFront(nil)
            }
        } catch { message = error.localizedDescription }
    }

    static func annotatedFirstScreen(_ raw: CGImage, rect: CGRect, operations: [EditOperation]) throws -> CGImage {
        guard !operations.isEmpty else { return raw }
        guard let top = raw.cropping(to: CGRect(origin: .zero, size: rect.size)) else { throw PicGlideError.invalidImage }
        let marked = try ImageRenderer.render(source: top, originalBounds: rect, operations: operations)
        let ctx = try ImageRenderer.context(width: raw.width, height: raw.height)
        ctx.draw(raw, in: CGRect(x: 0, y: 0, width: raw.width, height: raw.height))
        ctx.draw(marked.image, in: CGRect(x: 0, y: CGFloat(raw.height)-rect.height, width: rect.width, height: rect.height))
        guard let image = ctx.makeImage() else { throw PicGlideError.invalidImage }
        return image
    }

    func editResult() {
        guard let output else { return }
        controls?.orderOut(nil)
        delegate.model.confirmLeaving {
            guard self.active else { return }
            self.delegate.showViewer()
            self.delegate.model.useUntitledImage(RenderedImage(image: output, bounds: CGRect(x: 0, y: 0, width: output.width, height: output.height)))
            self.cancel()
        }
        if active { controls?.makeKeyAndOrderFront(nil) }
    }

    private func showNotice(_ text: String) {
        let alert = NSAlert(); alert.messageText = text
        panel?.orderOut(nil); alert.runModal(); panel?.makeKeyAndOrderFront(nil)
    }
}

private struct ScrollControls: View {
    let session: CaptureSession
    static let previewInset: CGFloat = 4
    static let footerHeight: CGFloat = 68
    let previewHeight: CGFloat
    var body: some View {
        VStack(spacing: 0) {
            if let thumbnail = session.thumbnail {
                Group {
                    if session.finished {
                        Image(nsImage: thumbnail).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        GeometryReader { proxy in
                            Image(nsImage: thumbnail).resizable().interpolation(.high)
                                .aspectRatio(contentMode: .fill)
                                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
                                .clipped()
                        }
                        .frame(height: previewHeight)
                        .accessibilityLabel("滚动预览")
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .padding(Self.previewInset)
            }
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    Text(session.message).font(.system(size: 12)).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(action: session.cancel) {
                        Image(systemName: "xmark").frame(width: 24, height: 24)
                    }.buttonStyle(ClickableButtonStyle(help: "取消（Esc）")).accessibilityLabel("取消")
                }
                if session.finished {
                    HStack {
                        Button("复制", action: session.copyResult)
                        Button("保存…", action: session.saveResult)
                        Button("继续编辑", action: session.editResult)
                    }
                } else {
                    HStack {
                        Button(session.automatic ? "停止自动" : "自动向下", action: session.toggleAuto)
                        Spacer(minLength: 4)
                        Button("结束并复制") { session.finishScroll() }
                            .buttonStyle(.borderedProminent)
                            .contextMenu {
                                Button("预览长图…") { session.finishScroll(copyImmediately: false) }
                            }
                    }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: Self.footerHeight)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }
}
