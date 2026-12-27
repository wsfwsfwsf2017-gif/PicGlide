import SwiftUI
import PicGlideCore

@MainActor
final class CaptureSelection: NSView {
    unowned let session: CaptureSession
    let screen: CaptureScreen
    let model: ViewerModel
    private let canvas: NSHostingView<ImageCanvas>
    private let mask = SelectionMask()
    private var bar: NSHostingView<CaptureToolbar>?
    private var anchor: CGPoint?
    private var original = CGRect.zero
    private var handle: CropAdjustment?
    private var dragged = false
    private var locked = false
    var hasSelection: Bool { locked }
    private(set) var region: CGRect
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(screen: CaptureScreen, session: CaptureSession, model: ViewerModel) {
        self.screen = screen; self.session = session; self.model = model
        let mouse = NSEvent.mouseLocation
        region = screen.object(at: CGPoint(x: mouse.x - screen.screen.frame.minX, y: screen.screen.frame.maxY - mouse.y))
        canvas = NSHostingView(rootView: ImageCanvas(model: model, fixedToScreen: true))
        super.init(frame: screen.bounds)
        for view in [canvas as NSView, mask] {
            view.frame = bounds; view.autoresizingMask = [.width, .height]; addSubview(view)
        }
        mask.region = region
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        if let bar, bar.frame.contains(p) { return bar.hitTest(p) ?? bar }
        if let editor = model.canvas?.textEditor, !editor.isHidden,
           editor.bounds.contains(editor.convert(p, from: self)) { return canvas.hitTest(p) }
        if locked && model.tool != .hand && region.contains(p) && edge(at: p) == nil {
            return canvas.hitTest(p) ?? self
        }
        return bounds.contains(p) ? self : nil
    }

    private func edge(at p: CGPoint) -> CropAdjustment? {
        guard locked else { return nil }
        return CropAdjustment.allCases.first { h in
            let v = h.point(in: region)
            return h != .move && abs(v.x - p.x) <= 5 && abs(v.y - p.y) <= 5
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !locked { region = screen.object(at: p); mask.region = region }
        model.canvas?.trackPointer(at: event.locationInWindow)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if model.textDraft != nil { _ = model.finishTextDraft(); return }
        if locked && event.clickCount == 2 && region.contains(p) {
            session.copyResult(); return
        }
        window?.makeFirstResponder(self)
        if !locked { region = screen.object(at: p); mask.region = region }
        anchor = p; original = region; dragged = false
        handle = edge(at: p) ?? (locked && region.contains(p) ? .move : nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let p = convert(event.locationInWindow, from: nil)
        let delta = CGPoint(x: p.x-anchor.x, y: p.y-anchor.y)
        guard dragged || hypot(delta.x, delta.y) >= 3 else { return }
        dragged = true
        if let handle { region = handle.applying(to: original, delta: delta, within: bounds) }
        else {
            region = CGRect(x: min(anchor.x,p.x), y: min(anchor.y,p.y), width: abs(delta.x), height: abs(delta.y)).intersection(bounds)
        }
        bar?.isHidden = true; mask.region = region
    }

    override func mouseUp(with event: NSEvent) {
        guard anchor != nil else { return }
        anchor = nil
        if region.width < 1 || region.height < 1 { region = original }
        locked = true; mask.locked = true; mask.region = region
        if session.scrollOnSelection { session.startScrolling(); return }
        if bar == nil {
            let toolbar = NSHostingView(rootView: CaptureToolbar(session: session, model: model))
            addSubview(toolbar); bar = toolbar
        }
        positionBar()
    }

    func positionBar() {
        guard let bar else { return }
        let size = bar.fittingSize
        let x = max(0, min(bounds.width - size.width, region.maxX - size.width))
        let y = region.maxY + size.height + 8 <= bounds.height ? region.maxY + 6 : max(0, region.minY - size.height - 6)
        bar.frame = CGRect(origin: CGPoint(x: x, y: y), size: size); bar.isHidden = false
    }
}

private final class SelectionMask: NSView {
    var region = CGRect.zero { didSet { needsDisplay = true } }
    var locked = false
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let dim = NSBezierPath(rect: bounds)
        dim.appendRect(region); dim.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.38).setFill(); dim.fill()
        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: region.insetBy(dx: 0.5, dy: 0.5)); border.lineWidth = 1; border.stroke()
        if locked {
            NSColor.white.setFill()
            for edge in CropAdjustment.allCases where edge != .move {
                let p = edge.point(in: region)
                NSBezierPath(rect: CGRect(x: p.x-2, y: p.y-2, width: 4, height: 4)).fill()
            }
        }
    }
}

private struct CaptureToolbar: View {
    let session: CaptureSession
    @Bindable var model: ViewerModel
    var body: some View {
        HStack(spacing: 3) {
            ForEach([EditTool.rectangle, .pencil, .text, .mosaic], id: \.self) { tool in
                action(tool.title, tool.symbol, selected: model.tool == tool) {
                    model.chooseTool(model.tool == tool ? .hand : tool)
                }
            }
            ToolSettings(model: model)
            Divider().frame(height: 22)
            action("撤销", "arrow.uturn.backward", run: model.undo).disabled(!model.canUndo)
            action("滚动截图", "scroll", disabledReason: session.outputBlockReason, run: session.startScrolling)
            action("保存", "square.and.arrow.down", disabledReason: session.outputBlockReason, run: session.saveResult)
            action("取消", "xmark", run: session.cancel)
            action("完成并复制", "checkmark", prominent: true, disabledReason: session.outputBlockReason, run: session.copyResult)
        }
        .padding(4)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.18)).allowsHitTesting(false) }
        .fixedSize().onChange(of: model.tool) { _, _ in DispatchQueue.main.async { session.selection?.positionBar() } }
    }
    private func action(_ name: String, _ symbol: String, selected: Bool = false,
                        prominent: Bool = false, disabledReason: String? = nil, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Group {
                if prominent && model.pendingMosaicCount > 0 {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                }
            }.frame(width: 38, height: 36).contentShape(Rectangle())
        }
        .buttonStyle(ClickableButtonStyle(selected: selected, prominent: prominent, help: disabledReason ?? name))
        .disabled(disabledReason != nil)
        .accessibilityLabel(name)
    }
}
