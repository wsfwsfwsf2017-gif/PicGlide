import AppKit
// Older SDKs lack concurrency annotations for the shareable-content snapshot.
@preconcurrency import ScreenCaptureKit
import ApplicationServices
import PicGlideCore

typealias ScrollFrameReader = @MainActor () async throws -> CGImage

/// AppKit screen points are bottom-up; Quartz and captured pixels are top-down.
@MainActor
struct CaptureScreen {
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let windows: [SCWindow]
    let source: CGImage
    let quartzBounds: CGRect

    static func freeze() async throws -> Self {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main,
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
        else { throw PicGlideError.invalidImage }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw PicGlideError.invalidImage }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = Int((screen.frame.width * CGFloat(filter.pointPixelScale)).rounded())
        config.height = Int((screen.frame.height * CGFloat(filter.pointPixelScale)).rounded())
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        // Quartz provides explicit front-to-back ordering, including overlapping windows.
        let order = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        let available = Dictionary(uniqueKeysWithValues: content.windows.map { ($0.windowID, $0) })
        let windows = order.compactMap { ($0[kCGWindowNumber as String] as? UInt32).flatMap { available[$0] } }
            .filter { $0.windowLayer == 0 && $0.frame.width > 1 && $0.frame.height > 1 }
        return Self(screen: screen, displayID: id, windows: windows, source: image, quartzBounds: CGDisplayBounds(id))
    }

    var bounds: CGRect { CGRect(origin: .zero, size: screen.frame.size) }

    func pixels(_ local: CGRect) -> CGRect {
        local.intersection(bounds).applying(CGAffineTransform(scaleX: CGFloat(source.width)/bounds.width,
                                                             y: CGFloat(source.height)/bounds.height)).integral
    }

    func window(at local: CGPoint) -> SCWindow? {
        let point = CGPoint(x: local.x + quartzBounds.minX, y: local.y + quartzBounds.minY)
        return windows.first { $0.frame.contains(point) }
    }

    func object(at local: CGPoint) -> CGRect {
        guard let window = window(at: local) else { return bounds }
        var rect = window.frame
        if AXIsProcessTrusted(), let pid = window.owningApplication?.processID {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.06)
            var element: AXUIElement?
            if AXUIElementCopyElementAtPosition(app, Float(local.x + quartzBounds.minX), Float(local.y + quartzBounds.minY), &element) == .success,
               let element {
                func attribute(_ name: CFString) -> AXValue? {
                    var raw: CFTypeRef?
                    guard AXUIElementCopyAttributeValue(element, name, &raw) == .success,
                          let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
                    return (raw as! AXValue)
                }
                var origin = CGPoint.zero, size = CGSize.zero
                if let pos = attribute(kAXPositionAttribute as CFString), let ext = attribute(kAXSizeAttribute as CFString),
                   AXValueGetValue(pos, .cgPoint, &origin), AXValueGetValue(ext, .cgSize, &size) {
                    let item = rect.intersection(CGRect(origin: origin, size: size))
                    if item.width >= 3 && item.height >= 3 { rect = item }
                }
            }
        }
        return rect.offsetBy(dx: -quartzBounds.minX, dy: -quartzBounds.minY).intersection(bounds)
    }

    func scrollSource(region: CGRect, excluding ids: Set<Int>) async throws -> ScrollFrameReader {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw PicGlideError.invalidImage }
        let filter = SCContentFilter(display: display, excludingWindows: content.windows.filter { ids.contains(Int($0.windowID)) })
        let config = SCStreamConfiguration()
        config.sourceRect = region
        let rect = pixels(region)
        config.width = Int(rect.width); config.height = Int(rect.height)
        config.showsCursor = false
        return { try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) }
    }
}
