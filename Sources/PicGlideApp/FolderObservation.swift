import Foundation

/// Directory events keep the arrows and count current, even when the folder had only one image.
final class FolderObservation {
    let directory: URL
    private let source: DispatchSourceFileSystemObject

    init?(_ directory: URL, onChange: @escaping @MainActor @Sendable () -> Void) {
        let descriptor = open(directory.path, O_EVTONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        self.directory = directory
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete, .revoke], queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { onChange() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    deinit { source.cancel() }
}
