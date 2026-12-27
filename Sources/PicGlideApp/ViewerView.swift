import SwiftUI

private typealias ToolOptionsState = SwiftUI.State<Bool>

struct ViewerView: View {
    @Bindable var model: ViewerModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @FocusState private var focusedBrowserControl: BrowserControl?

    private enum BrowserControl: Hashable { case previous, next, zoom }

    private var canvasColor: Color {
        colorScheme == .dark ? Color(white: 0.085) : Color(white: 0.91)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                canvasColor
                ImageCanvas(model: model)
                    .padding(.top, 40)
                    .padding(.bottom, model.isEditing ? model.editorPanelHeight + 20 : 0)
                if model.frame != nil, model.files.count > 1, !model.isEditing, !model.isBusy,
                   model.navigationHover != 0 {
                    navigationButton(model.navigationHover)
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: model.navigationHover < 0 ? .leading : .trailing)
                        .padding(.horizontal, 16).padding(.top, 40)
                        .transition(.opacity)
                }
                if model.frame == nil && !model.isLoading && !model.isCreatingCanvas { emptyView }
                if model.isLoading || model.isPreparingEdit || model.isSaving || model.isCreatingCanvas || model.isFilling {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.small)
                        Text(model.isSaving ? "正在保存" : model.isCreatingCanvas ? "正在创建画布" : model.isFilling ? "正在填色，Esc 可取消" : model.isPreparingEdit ? "正在准备编辑" : "正在打开图片")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
                if model.frame != nil {
                    VStack(spacing: 0) {
                        header(showDimensions: geometry.size.width >= 800)
                        if let error = model.loadingError, !model.isLoading {
                            Text(error)
                                .font(.system(size: 13))
                                .lineLimit(3)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                                .frame(maxWidth: 400)
                                .allowsHitTesting(false)
                                .accessibilityIdentifier("file.openError")
                        }
                        Spacer(minLength: 0)
                        if model.isEditing || model.controlsVisible {
                            controls
                                .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 6)))
                        }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 20)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.controlsVisible)
                }
            }
        }
        .ignoresSafeArea()
        .frame(minWidth: 600, minHeight: 400)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: model.navigationHover)
        .onChange(of: focusedBrowserControl) { _, control in
            model.toolbarFocused = control != nil
            model.revealControls()
        }

    }

    private func navigationButton(_ direction: Int) -> some View {
        let previous = direction < 0
        let enabled = previous ? model.index > 0 : model.index + 1 < model.files.count
        let title = previous ? "上一张" : "下一张"
        return Button { model.navigate(direction) } label: {
            Image(systemName: previous ? "chevron.left" : "chevron.right")
                .font(.system(size: 19, weight: .medium)).frame(width: 44, height: 112)
                .contentShape(Rectangle())
        }
        .buttonStyle(ClickableButtonStyle(help: enabled ? "\(title)（方向键）" : previous ? "第一张" : "最后一张"))
        .disabled(!enabled || model.isLoading || !model.canNavigate)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
        .accessibilityLabel(title)
    }

    private var emptyView: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
                .frame(width: 120, height: 120).accessibilityHidden(true)
            Text("PicGlide").font(.system(size: 28, weight: .medium, design: .rounded))
            Text(model.loadingError ?? "拖入或打开图片，也可以新建画布")
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 390)
            HStack(spacing: 10) {
                Button(action: model.newCanvasPanel) {
                    Text("新建画布").fontWeight(.medium).padding(.horizontal, 18).padding(.vertical, 10)
                }
                .buttonStyle(ClickableButtonStyle(prominent: true, help: "新建画布（⌘N）"))
                .accessibilityIdentifier("file.new")
                Button(action: model.openPanel) {
                    Text("打开图片").fontWeight(.medium).padding(.horizontal, 18).padding(.vertical, 10)
                }
                .buttonStyle(ClickableButtonStyle(help: "打开图片（⌘O）"))
                .accessibilityIdentifier("file.open")
            }
            .disabled(model.isBusy)
        }
    }

    private func header(showDimensions: Bool) -> some View {
        HStack(spacing: 12) {
            Spacer().frame(width: 58)
            HStack(spacing: 8) {
                DocumentName(name: model.documentName)
                    .layoutPriority(1)
                if showDimensions {
                    Text(model.dimensions).font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary).fixedSize()
                }
                if model.isDirty {
                    Text("未保存").foregroundStyle(.secondary).fixedSize()
                        .accessibilityIdentifier("file.unsaved")
                } else if model.savedFeedback {
                    Text("已保存").foregroundStyle(.secondary).fixedSize()
                        .accessibilityIdentifier("file.saved")
                }
            }
            .font(.system(size: 11)).frame(maxWidth: .infinity)
            HStack(spacing: 6) {
                Button(action: model.toggleEditing) {
                    Text("编辑")
                        .font(.system(size: 13, weight: .medium)).lineLimit(1)
                        .frame(width: 76, height: 32)
                }
                .buttonStyle(ClickableButtonStyle(selected: model.isEditing, help: model.editHelp))
                .disabled(!model.canToggleEditing)
                .accessibilityIdentifier("edit.toggle")
                .accessibilityAddTraits(model.isEditing ? .isSelected : [])
                .padding(.trailing, 6)
                Button(action: model.restoreEdits) {
                    Text("舍弃修改…").font(.system(size: 13, weight: .medium)).frame(width: 76, height: 32)
                }
                .buttonStyle(ClickableButtonStyle(help: model.restoreHelp))
                .disabled(!model.canRestore).accessibilityLabel("舍弃修改").accessibilityIdentifier("file.discard")
                Button { model.save(asCopy: true) } label: {
                    Text("另存为…").font(.system(size: 13, weight: .medium)).frame(width: 76, height: 32)
                }
                .buttonStyle(ClickableButtonStyle(help: model.canSaveCopy ? "另存为（⇧⌘S）" : model.saveHelp))
                .disabled(!model.canSaveCopy).accessibilityLabel("另存为").accessibilityIdentifier("file.saveCopy")
                Button { model.save() } label: {
                    Text("保存").font(.system(size: 13, weight: .medium)).frame(width: 52, height: 32)
                }
                .buttonStyle(ClickableButtonStyle(prominent: model.isDirty, help: model.saveHelp))
                .disabled(!model.canSave).accessibilityLabel("保存").accessibilityIdentifier("file.save")
            }
        }
        .frame(height: 40)
        .background(CursorRegion(cursor: .arrow))
    }

    private var controls: some View {
        HStack(spacing: 4) {
            if model.isEditing {
                ForEach([EditTool.hand, .pencil, .rectangle, .text, .mosaic, .crop, .fill], id: \.self) { tool in
                    let help = tool == .text ? "点击图片添加文字" : tool.title
                    Button { model.chooseTool(tool) } label: {
                        Image(systemName: tool.symbol).font(.system(size: 15, weight: .medium))
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(ClickableButtonStyle(selected: model.tool == tool,
                        help: model.pendingCrop != nil ? "先确认裁剪" : help))
                    .disabled(!model.canChooseTool)
                    .accessibilityLabel(tool.title).accessibilityIdentifier("tool.\(tool.rawValue)")
                    .accessibilityAddTraits(model.tool == tool ? .isSelected : [])
                }
                ToolSettings(model: model, reserveSpace: true)
                separator
                iconButton(model.undoTitle, symbol: "arrow.uturn.backward", enabled: model.canUndo,
                           help: model.pendingCrop != nil ? "先确认裁剪" : model.canUndo ? "\(model.undoTitle)（⌘Z）" : "无法撤销", action: model.undo)
                iconButton(model.redoTitle, symbol: "arrow.uturn.forward", enabled: model.canRedo,
                           help: model.pendingCrop != nil ? "先确认裁剪" : model.canRedo ? "\(model.redoTitle)（⇧⌘Z）" : "无法重做", action: model.redo)
                separator
            } else if !model.isUntitled {
                iconButton("上一张", symbol: "chevron.left", enabled: model.index > 0 && model.canNavigate,
                           help: model.index > 0 ? "上一张（← / ↑）" : "第一张") { model.navigate(-1) }
                    .focused($focusedBrowserControl, equals: .previous)
                Text("\(model.index + 1) / \(model.files.count)")
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).frame(width: 78)
                    .accessibilityLabel("第 \(model.index + 1) 张，共 \(model.files.count) 张")
                iconButton("下一张", symbol: "chevron.right", enabled: model.index + 1 < model.files.count && model.canNavigate,
                           help: model.index + 1 < model.files.count ? "下一张（→ / ↓）" : "最后一张") { model.navigate(1) }
                    .focused($focusedBrowserControl, equals: .next)
                separator
            }
            zoomMenu
        }
        .padding(.horizontal, 10).frame(height: 48)
        .frame(width: model.isEditing ? nil : model.isUntitled ? 112 : 280)
        .background(CursorRegion(cursor: .arrow, model: model))
        .background {
            if reduceTransparency {
                RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .windowBackgroundColor))
            } else {
                RoundedRectangle(cornerRadius: 14).fill(.regularMaterial)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(colorScheme == .dark ? 0.14 : 0.1)))
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.2 : 0.08), radius: 10, y: 4)
        .onHover { hover in model.toolbarHovered = hover; model.revealControls() }
        .disabled(model.isBusy)
    }

    private var zoomMenu: some View {
        Menu {
            Button("适应窗口（⌘0）") { model.setZoom(actualSize: false) }
            Button("原始尺寸（⌘1）") { model.setZoom(actualSize: true) }
        } label: {
            HStack(spacing: 4) {
                Text("\(Int(model.zoomPercentage.rounded()))%")
                    .font(.system(size: 12, design: .monospaced)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
            }.frame(width: 72, height: 32)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 72, height: 32)
        .background(CursorRegion(cursor: .pointingHand, help: "缩放"))
        .accessibilityLabel("缩放比例").accessibilityIdentifier("view.zoom")
        .focused($focusedBrowserControl, equals: .zoom)
    }

    private var separator: some View {
        Rectangle().fill(.primary.opacity(0.12)).frame(width: 1, height: 19).padding(.horizontal, 2)
    }

    private func iconButton(_ title: String, symbol: String, enabled: Bool = true, help: String? = nil,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 14, weight: .medium)).frame(width: 32, height: 32) }
            .buttonStyle(ClickableButtonStyle(help: help ?? title)).disabled(!enabled).accessibilityLabel(title)
    }
}

private struct DocumentName: View {
    let name: String
    @ToolOptionsState private var showingName = false

    var body: some View {
        Button { showingName.toggle() } label: {
            Text(name)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1).truncationMode(.middle)
                .padding(.vertical, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .onKeyPress(.return) { showingName = true; return .handled }
        .background(CursorRegion(cursor: .pointingHand, help: name))
        .accessibilityIdentifier("file.name")
        .accessibilityHint("查看和复制完整文件名")
        .popover(isPresented: $showingName, arrowEdge: .bottom) {
            FileNameDetails(name: name) { showingName = false }
        }
        .onChange(of: name) { _, _ in showingName = false }
    }
}

struct FileNameDetails: View {
    let name: String
    var pasteboard: NSPasteboard = .general
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(name).textSelection(.enabled)
                .frame(maxWidth: 360, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Button("复制文件名") {
                pasteboard.clearContents()
                pasteboard.setString(name, forType: .string)
                close()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(12)
    }
}

struct CropControls: View {
    static let size = NSSize(width: 280, height: 48)
    @Bindable var model: ViewerModel

    var body: some View {
        HStack(spacing: 4) {
            if let crop = model.pendingCrop {
                VStack(alignment: .leading, spacing: 2) {
                    Text("待确认裁剪").font(.system(size: 12, weight: .medium))
                    Text("\(Int(crop.integral.width)) × \(Int(crop.integral.height)) px")
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(.primary)
                        .accessibilityLabel("裁剪尺寸")
                }
                .lineLimit(1).minimumScaleFactor(0.9).frame(width: 112, alignment: .leading)
            }
            Button(action: model.cancelCrop) {
                Text("取消裁剪").font(.system(size: 13)).frame(width: 72, height: 32)
            }
            .buttonStyle(ClickableButtonStyle(help: "取消裁剪（Esc）")).keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("crop.cancel")
            Button(action: model.applyCrop) {
                Text("裁剪 ↵").font(.system(size: 13, weight: .medium)).frame(width: 64, height: 32)
            }
            .buttonStyle(ClickableButtonStyle(prominent: true, help: "裁剪（Enter）")).keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("crop.apply")
        }
        .padding(8).frame(width: Self.size.width, height: Self.size.height)
        .background(CursorRegion(cursor: .arrow))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
        .disabled(model.isBusy || model.isDrawing)
    }
}

struct ToolSettings: View {
    @Bindable var model: ViewerModel
    var reserveSpace = false
    @ToolOptionsState private var showsToolOptions = false
    private var showsColor: Bool { [.pencil, .rectangle, .fill, .text].contains(model.parameterTool) }
    private var hasToolOptions: Bool { [.pencil, .rectangle, .mosaic, .text].contains(model.parameterTool) }

    var body: some View {
        HStack(spacing: 4) {
            if reserveSpace || showsColor || hasToolOptions {
                Divider().frame(height: 19)
                if reserveSpace || showsColor { colorControl.disabled(!showsColor) }
                if reserveSpace || hasToolOptions { parameterControl.disabled(!hasToolOptions) }
            }
        }
        .onChange(of: model.tool) { _, _ in showsToolOptions = false }
        .onChange(of: model.selectedTextID) { _, _ in showsToolOptions = false }
        .onChange(of: model.isEditing) { _, _ in showsToolOptions = false }
        .onChange(of: model.isBusy) { _, busy in if busy { showsToolOptions = false } }
        .onChange(of: showsToolOptions) { _, isOpen in
            if !isOpen {
                model.finishTextStyle()
                if model.textDraft != nil { model.canvas?.focusTextInput() }
            }
        }
    }
    private var colorControl: some View {
        SimpleColorPicker(color: NSColor(cgColor: model.parameterInk.cgColor) ?? .black,
            label: "\(model.parameterTool.title)颜色", onChange: model.setParameterColor, onClose: model.finishTextStyle)
            .frame(width: 44, height: 24)
            .background(CursorRegion(cursor: .pointingHand, help: showsColor ? "颜色与透明度" : "当前工具无需颜色"))
    }

    private var parameterControl: some View {
        Button { showsToolOptions.toggle() } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 14, weight: .medium)).frame(width: 32, height: 32)
        }
        .buttonStyle(ClickableButtonStyle(selected: showsToolOptions,
            help: hasToolOptions ? "工具参数" : "当前工具无需参数"))
        .accessibilityLabel("工具参数").accessibilityIdentifier("tool.parameters")
        .popover(isPresented: $showsToolOptions, arrowEdge: .bottom) { toolOptions }
    }

    @ViewBuilder private var toolOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.parameterTool {
            case .mosaic:
                parameter("大小", value: $model.mosaicDiameter, range: 8...512, unit: "px", id: "mosaicDiameter", sliderWidth: 100)
                parameter("颗粒", value: $model.blockSize, range: 4...64, unit: "px", id: "blockSize", sliderWidth: 100)
            case .pencil, .rectangle:
                parameter("粗细", value: $model.lineWidth, range: 1...64, unit: "px", id: "lineWidth", sliderWidth: 100)
            case .text:
                parameter("字号", value: Binding(get: { model.parameterTextSize }, set: { model.changeTextStyle(fontSize: $0) }),
                    range: 8...512, unit: "px", id: "textSize", sliderWidth: 100)
                Toggle("加粗", isOn: Binding(get: { model.parameterTextBold }, set: { model.changeTextStyle(bold: $0) }))
                    .accessibilityIdentifier("parameter.textBold")
            default: EmptyView()
            }
        }
        .font(.system(size: 12)).padding(14)
    }

    private func parameter(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                           unit: String, id: String, sliderWidth: CGFloat) -> some View {
        HStack(spacing: 5) {
            Text(title).foregroundStyle(.secondary).fixedSize()
            ParameterSlider(value: value, range: range, label: title)
                .frame(width: sliderWidth, height: 24)
            ParameterField(value: value, range: range, label: "\(model.parameterTool.title)\(title)", id: id, model: model)
                .frame(width: 48, height: 24)
                .background(CursorRegion(cursor: .iBeam, help: title))
            Text(unit).foregroundStyle(.secondary).fixedSize()
        }
    }

}
