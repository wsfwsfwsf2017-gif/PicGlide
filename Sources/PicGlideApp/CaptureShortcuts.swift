import AppKit
import Carbon
import ServiceManagement

@MainActor
final class CaptureShortcuts: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let loginItem = NSMenuItem()
    private let accessItem = NSMenuItem()
    private var registrations: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private var escapeRegistration: EventHotKeyRef?
    private weak var scrollingSession: CaptureSession?
    private unowned let delegate: AppDelegate
    private let service = SMAppService.mainApp
    private let attemptedKey = "didConfigureLoginItem"

    init(delegate: AppDelegate) {
        self.delegate = delegate
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        func add(_ title: String, _ action: Selector) -> NSMenuItem {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            return entry
        }
        if let icon = NSApp.applicationIconImage?.copy() as? NSImage {
            let side = min(NSStatusBar.system.thickness, 24)
            icon.size = NSSize(width: side, height: side)
            item.button?.imageScaling = .scaleNone
            icon.isTemplate = false
            item.button?.image = icon
        }
        item.button?.setAccessibilityLabel("PicGlide")
        item.button?.toolTip = "PicGlide"
        let normal = add("截图　⌥1", #selector(screenshot))
        let scroll = add("滚动截图　⌥2", #selector(scrollshot))
        menu.addItem(.separator())
        _ = add("打开主窗口", #selector(show))
        loginItem.target = self; loginItem.action = #selector(toggleLogin); menu.addItem(loginItem)
        accessItem.target = self
        menu.addItem(accessItem)
        menu.addItem(.separator())
        _ = add("退出 PicGlide", #selector(quit))
        item.menu = menu

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == 0x50474C44 else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated {
                let shortcuts = Unmanaged<CaptureShortcuts>.fromOpaque(context).takeUnretainedValue()
                switch id.id {
                case 1, 2: shortcuts.delegate.startCapture(scrolling: id.id == 2)
                case 3: shortcuts.scrollingSession?.cancel()
                default: break
                }
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        for (key, id, entry) in [(kVK_ANSI_1, 1, normal), (kVK_ANSI_2, 2, scroll)] {
            var ref: EventHotKeyRef?
            if installed == noErr, RegisterEventHotKey(UInt32(key), UInt32(optionKey),
                EventHotKeyID(signature: 0x50474C44, id: UInt32(id)), GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                registrations.append(ref)
            } else {
                entry.title += "（快捷键不可用）"
                item.button?.toolTip = "截图快捷键未能全部注册，请从菜单选择"
            }
        }
        if Bundle.main.bundleURL.standardizedFileURL.path == "/Applications/PicGlide.app",
           !UserDefaults.standard.bool(forKey: attemptedKey) {
            do {
                // A fresh install can report notFound until the first registration.
                if service.status != .enabled && service.status != .requiresApproval { try service.register() }
                UserDefaults.standard.set(true, forKey: attemptedKey)
            } catch { loginItem.toolTip = error.localizedDescription }
        }
        menuNeedsUpdate(menu)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let pending = service.status == .requiresApproval
        loginItem.title = pending ? "开机启动（前往系统设置批准…）" : "开机启动"
        loginItem.state = pending ? .mixed : service.status == .enabled ? .on : .off
        Self.updateAccessItem(accessItem, trusted: AXIsProcessTrusted())
    }

    static func updateAccessItem(_ item: NSMenuItem, trusted: Bool) {
        item.title = "授权控件识别与自动滚动…"
        item.action = #selector(requestAccess)
        item.isHidden = trusted
    }
    @objc private func screenshot() { delegate.startCapture(scrolling: false) }
    @objc private func scrollshot() { delegate.startCapture(scrolling: true) }
    @objc private func show() { delegate.showViewer() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func requestAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
    @objc private func toggleLogin() {
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
            UserDefaults.standard.set(true, forKey: attemptedKey)
        } catch { delegate.model.showError(error) }
    }

    func enableScrollEscape(for session: CaptureSession) -> Bool {
        guard handler != nil, escapeRegistration == nil,
              RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: 0x50474C44, id: 3),
                                  GetApplicationEventTarget(), 0, &escapeRegistration) == noErr else { return false }
        scrollingSession = session
        return true
    }

    func disableScrollEscape() {
        scrollingSession = nil
        if let escapeRegistration { UnregisterEventHotKey(escapeRegistration); self.escapeRegistration = nil }
    }

    func stop() {
        disableScrollEscape()
        registrations.forEach { UnregisterEventHotKey($0) }; registrations.removeAll()
        if let handler { RemoveEventHandler(handler); self.handler = nil }
        NSStatusBar.system.removeStatusItem(item)
    }
}
