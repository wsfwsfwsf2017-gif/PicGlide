import AppKit
import Testing
import PicGlideCore
@testable import PicGlideApp

private func fixtureDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.resolvingSymlinksInPath()
}

@MainActor private func waitForDocument(_ ready: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(4)
    while !ready(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    try #require(ready())
}

@MainActor @Test func documentNavigationRetainsLastGoodFrame() async throws {
    _ = NSApplication.shared
    let folder = try fixtureDirectory(), other = try fixtureDirectory()
    defer { for url in [folder, other] { try? FileManager.default.removeItem(at: url) } }
    let one = folder.appendingPathComponent("1.png"), two = folder.appendingPathComponent("2.png")
    let ten = folder.appendingPathComponent("10.png"), corrupt = other.appendingPathComponent("bad.png")
    let image = try CanvasSize(width: 128, height: 96).makeImage()
    for url in [one, ten] { try ImageFiles.save(image: image, format: .png, to: url) }
    try Data([5, 9]).write(to: corrupt)
    let model = ViewerModel()
    defer { model.closeDocument() }
    model.requestOpen(one)
    try await waitForDocument { !model.isLoading }
    let id = model.imageID
    model.requestOpen(corrupt)
    try await waitForDocument { !model.isLoading }
    #expect(model.frame != nil && model.loadingError != nil)
    #expect(model.currentURL == one && model.files == [one, ten] && model.imageID == id)
    model.requestOpen(one)
    try await waitForDocument { !model.isLoading }
    try ImageFiles.save(image: image, format: .png, to: two)
    model.navigate(1)
    try await waitForDocument { !model.isLoading }
    #expect(model.currentURL == two && model.files == [one, two, ten])
    try FileManager.default.removeItem(at: ten)
    model.navigate(-1)
    try await waitForDocument { !model.isLoading }
    #expect(model.currentURL == one && model.files == [one, two])
    try Data([3]).write(to: two)
    try ImageFiles.save(image: image, format: .png, to: ten)
    model.navigate(1)
    try await waitForDocument { !model.isLoading }
    #expect(model.currentURL == ten && model.frame != nil)
    model.requestOpen(one)
    model.requestOpen(ten)
    try await waitForDocument { !model.isLoading }
    #expect(model.currentURL == ten)
}

@MainActor @Test func documentSavePreservesFullSourceAndNewerNavigation() async throws {
    _ = NSApplication.shared
    let folder = try fixtureDirectory(), other = try fixtureDirectory()
    defer { for url in [folder, other] { try? FileManager.default.removeItem(at: url) } }
    let original = folder.appendingPathComponent("1.png"), otherPhoto = folder.appendingPathComponent("2.png")
    let copy = other.appendingPathComponent("copy.png")
    let image = try CanvasSize(width: 2400, height: 100).makeImage()
    for url in [original, otherPhoto] { try ImageFiles.save(image: image, format: .png, to: url) }
    let model = ViewerModel()
    defer { model.closeDocument() }
    model.requestOpen(original)
    try await waitForDocument { !model.isLoading }
    try #require(model.frame?.image.width == 2048)
    model.toggleEditing()
    try await waitForDocument { !model.isPreparingEdit }
    try FileManager.default.removeItem(at: original)
    try #require(model.commit(.crop(CGRect(x: 10, y: 5, width: 2111, height: 78))) != nil)
    var saved = false
    model.writeImage(to: try .confirmed(copy), format: .png) { saved = $0 }
    try await waitForDocument { !model.isSaving }
    #expect(saved && model.currentURL == copy && model.isEditing && !model.isDirty)
    #expect(try ImageMetadata.read(copy).pixelSize == CGSize(width: 2111, height: 78))
    model.undo()
    #expect(model.isDirty)
    model.redo()
    #expect(!model.isDirty)
    try #require(model.commit(.rectangle(CGRect(x: 25, y: 17, width: 5, height: 6), ink: model.ink, width: 2)) != nil)
    model.save()
    try await waitForDocument { !model.isSaving }
    #expect(!model.isDirty && model.isEditing && model.currentURL == copy)
    // Leave straight from the completion, before the other directory has been enumerated.
    let newCopy = folder.appendingPathComponent("3.png")
    model.writeImage(to: try .confirmed(newCopy), format: .png) { success in
        if success { model.requestOpen(copy) }
    }
    try await waitForDocument { !model.isSaving && !model.isLoading }
    try await Task.sleep(for: .milliseconds(200))
    #expect(model.currentURL == copy && model.files == [copy])
    try ImageFiles.save(image: image, format: .png, to: other.appendingPathComponent("extra.png"))
    try await waitForDocument { model.files.count == 2 }
    model.closeDocument()
    #expect(model.frame == nil && model.files.isEmpty && !model.isDirty)
}
