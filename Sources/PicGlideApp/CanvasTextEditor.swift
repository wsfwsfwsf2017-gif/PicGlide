import AppKit
import PicGlideCore

struct CanvasTextDraft: Equatable {
    let id: UUID
    var content: String
    let origin: CGPoint
    var fontSize: Double
    var bold: Bool
    var ink: Ink

    var isEmpty: Bool { content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func differs(from original: TextAnnotation?) -> Bool {
        guard let original else { return !isEmpty }
        return content != original.content || fontSize != original.fontSize || bold != original.bold || ink != original.ink
    }

    func patch(within bounds: CGRect) throws -> RenderedImage {
        try ImageRenderer.textPatch(content, at: origin, within: bounds, fontSize: fontSize, bold: bold, ink: ink)
    }
}

@MainActor
final class CanvasTextEditor: NSView, NSTextViewDelegate {
    let id: UUID
    let input = CanvasTextInput()
    private let scroll = NSScrollView()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private weak var canvas: CanvasView?
    private var previewDraft: CanvasTextDraft?
    private(set) var preview: TextOverlay?

    override var isFlipped: Bool { true }

    init(draft: CanvasTextDraft, canvas: CanvasView) {
        self.id = draft.id; self.canvas = canvas
        super.init(frame: .zero)
        input.string = draft.content
        input.delegate = self
        input.isRichText = false
        input.importsGraphics = false
        input.allowsUndo = true
        input.isHorizontallyResizable = true
        input.isVerticallyResizable = true
        input.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        input.textContainer?.containerSize = input.maxSize
        input.textContainer?.widthTracksTextView = false
        input.textContainer?.heightTracksTextView = false
        input.textContainer?.lineFragmentPadding = 0
        input.identifier = NSUserInterfaceItemIdentifier("drawing.text.content")
        input.setAccessibilityLabel("画布文字")
        input.setAccessibilityHelp("回车换行，Command 加回车完成，Escape 取消")
        input.setSelectedRange(NSRange(location: (draft.content as NSString).length, length: 0))
        input.finish = { [weak canvas] in _ = canvas?.model.finishTextDraft() }
        input.cancel = { [weak canvas] in canvas?.model.cancelTextDraft() }
        input.compositionChanged = { [weak self] in self?.updateDraft() }

        scroll.documentView = input
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 4
        scroll.layer?.masksToBounds = true
        scroll.backgroundColor = .textBackgroundColor
        input.drawsBackground = false
        input.insertionPointColor = .controlAccentColor
        addSubview(scroll)
        errorLabel.font = .systemFont(ofSize: 12)
        errorLabel.textColor = .labelColor
        errorLabel.drawsBackground = true
        errorLabel.backgroundColor = .windowBackgroundColor
        errorLabel.setAccessibilityLabel("文字输入错误")
        addSubview(errorLabel)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        let border = NSBezierPath(roundedRect: scroll.frame.insetBy(dx: -1, dy: -1), xRadius: 5, yRadius: 5)
        NSColor.white.withAlphaComponent(0.85).setStroke()
        border.lineWidth = 2; border.stroke()
        NSColor.controlAccentColor.setStroke()
        border.lineWidth = 1; border.stroke()
    }

    func position(draft: CanvasTextDraft, error: String?, in canvas: CanvasView) {
        let area = canvas.visibleRect.intersection(canvas.bounds).insetBy(dx: 8, dy: 8)
        guard area.width > 0, area.height > 0 else { return }
        let size = draft.fontSize * canvas.viewport.scale
        let font = NSFont.systemFont(ofSize: max(14, min(64, size)),
            weight: draft.bold ? .bold : .regular)
        if !input.hasMarkedText(), input.font != font { input.font = font }
        let lines = draft.content.components(separatedBy: .newlines)
        let textWidth = lines.reduce(CGFloat(0)) { width, line in
            max(width, (line as NSString).size(withAttributes: [.font: font]).width)
        }
        let textHeight = ceil((font.ascender - font.descender + font.leading) * CGFloat(lines.count)) + 14
        let width = min(area.width, max(166, min(440, ceil(textWidth) + 16)))
        let inputHeight = min(area.height, max(32, min(148, textHeight)))
        errorLabel.isHidden = error == nil
        errorLabel.stringValue = error ?? ""
        errorLabel.preferredMaxLayoutWidth = width
        let errorHeight = error == nil ? 0 : ceil(errorLabel.fittingSize.height) + 5
        let height = min(area.height, inputHeight + errorHeight)
        let textBounds = canvas.model.textOverlay.annotations[draft.id] == nil ? canvas.model.frame?.bounds : canvas.model.originalBounds
        let placed = textBounds.flatMap { try? ImageRenderer.textBounds(draft.content, at: draft.origin, within: $0,
            fontSize: draft.fontSize, bold: draft.bold) }
        let anchor = canvas.viewport.viewPoint(from: placed?.origin ?? draft.origin)
        let margin = 2 * canvas.viewport.scale - 6
        var origin = CGPoint(x: anchor.x + margin, y: anchor.y + margin)
        let assisted = input.hasMarkedText() || !(14...64).contains(size) ||
            textWidth + 12 > width || textHeight > inputHeight ||
            !area.contains(CGRect(origin: origin, size: CGSize(width: width, height: height))) ||
            lowContrast(draft.ink, at: placed?.origin ?? draft.origin, in: canvas)
        // Keep the native editor readable when the image itself cannot provide enough contrast or space.
        scroll.drawsBackground = assisted
        if !input.hasMarkedText() {
            let color = assisted ? NSColor.textColor : NSColor(cgColor: draft.ink.cgColor)
            if input.textColor != color { input.textColor = color }
        }
        let inset = assisted ? 5.0 : 4.0
        input.textContainerInset = NSSize(width: inset, height: inset)
        if assisted, let placed, let textBounds {
            if draft != previewDraft {
                preview = (try? draft.patch(within: textBounds)).map { patch in
                    let annotation = TextAnnotation(content: draft.content, fontSize: draft.fontSize,
                        bold: draft.bold, ink: draft.ink, patch: patch)
                    return TextOverlay(canvas.model.history.operations + [.text(id: draft.id, annotation: annotation)])
                }
                previewDraft = draft
            }
            let below = anchor.y + placed.height * canvas.viewport.scale + 6
            origin.y = below + height <= area.maxY ? below : anchor.y - height - 6
        } else {
            preview = nil
            previewDraft = nil
        }
        frame = canvas.backingAlignedRect(NSRect(x: min(area.maxX - width, max(area.minX, origin.x)),
            y: min(area.maxY - height, max(area.minY, origin.y)), width: width, height: height), options: .alignAllEdgesNearest)
        scroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: min(bounds.height, inputHeight)).insetBy(dx: 2, dy: 2)
        needsDisplay = true
        input.setFrameSize(NSSize(width: max(scroll.contentSize.width, ceil(textWidth) + 16),
            height: max(scroll.contentSize.height, textHeight)))
        errorLabel.frame = NSRect(x: 0, y: inputHeight + 4, width: bounds.width, height: max(0, height - inputHeight - 4))
    }

    private func lowContrast(_ ink: Ink, at point: CGPoint, in canvas: CanvasView) -> Bool {
        guard let frame = canvas.model.frame, frame.bounds.contains(point) else { return true }
        let x = floor((point.x - frame.bounds.minX) * CGFloat(frame.image.width) / frame.bounds.width)
        let y = floor((point.y - frame.bounds.minY) * CGFloat(frame.image.height) / frame.bounds.height)
        guard let pixel = frame.image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let color = NSBitmapImageRep(cgImage: pixel).colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB),
              color.alphaComponent > 0.9 else { return true }
        let foreground = 0.299 * ink.red + 0.587 * ink.green + 0.114 * ink.blue
        let background = 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent
        return abs(foreground - background) * ink.alpha < 0.22
    }

    func textDidChange(_ notification: Notification) { updateDraft() }

    private func updateDraft() {
        guard let canvas else { return }
        canvas.model.updateTextContent(input.string)
        canvas.updateTextEditor()
    }
}

@MainActor
final class CanvasTextInput: NSTextView {
    var finish: (() -> Void)?
    var cancel: (() -> Void)?
    var compositionChanged: (() -> Void)?

    // An input method can update marked text without sending textDidChange until it commits.
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        compositionChanged?()
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            if event.keyCode == 53 { cancel?(); return }
            if [36, 76].contains(event.keyCode), event.modifierFlags.contains(.command) { finish?(); return }
        }
        super.keyDown(with: event)
    }
}
