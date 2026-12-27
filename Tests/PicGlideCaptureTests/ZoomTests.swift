import AppKit
import Testing
import PicGlideCore
@testable import PicGlideApp

@MainActor @Test func shrinkingPreviewKeepsFullResolutionEditingSource() async throws {
    _ = NSApplication.shared
    let model = ViewerModel()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { model.closeDocument(); try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("wide.png")
    let source = try CanvasSize(width: 3200, height: 80).makeImage()
    try ImageFiles.save(image: source, format: .png, to: url)
    func waitForWidth(_ width: Int) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while model.frame?.image.width != width && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(model.frame?.image.width == width)
    }
    model.requestOpen(url)
    try await waitForWidth(2048)
    let preview = model.frame?.image
    model.updateZoom(scale: 1, backingScale: 1)
    try await waitForWidth(3200)
    model.updateZoom(scale: 0.5, backingScale: 1)
    try await waitForWidth(2048)
    #expect(model.frame?.image === preview)
    model.updateZoom(scale: 1, backingScale: 1)
    try await waitForWidth(3200)
    let original = model.frame?.image
    model.toggleEditing()
    try #require(model.isEditing)
    try FileManager.default.removeItem(at: url)
    model.updateZoom(scale: 0.5, backingScale: 1)
    try await waitForWidth(2048)
    model.updateZoom(scale: 1, backingScale: 1)
    try await waitForWidth(3200)
    #expect(model.frame?.image === original && model.frame?.bounds.width == 3200)
}
