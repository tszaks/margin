import Foundation

/// Watches one path with a DispatchSource vnode source. After a rename or delete it keeps trying to
/// re-open the path (atomic replace, `sed -i`, `git checkout`), then reports a change.
final class FileWatcher {
    private let path: String
    private let onEvent: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var generation = 0

    init(path: String, onEvent: @escaping () -> Void) {
        self.path = path
        self.onEvent = onEvent
        open(retriesLeft: 10)
    }

    deinit {
        // `source` is cancelled by stop(); deinit only runs after stop() in normal use.
        source?.cancel()
    }

    func stop() {
        generation += 1
        source?.cancel()
        source = nil
    }

    private func open(retriesLeft: Int) {
        let gen = generation
        let fd = Darwin.open(path, O_EVTONLY)
        guard fd >= 0 else {
            guard retriesLeft > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self, self.generation == gen else { return }
                self.open(retriesLeft: retriesLeft - 1)
            }
            return
        }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .delete, .attrib, .link, .revoke],
            queue: .main)
        src.setEventHandler { [weak self, weak src] in
            guard let self, let src, self.generation == gen else { return }
            let flags = src.data
            if flags.contains(.rename) || flags.contains(.delete) || flags.contains(.revoke) {
                src.cancel()
                self.source = nil
                self.generation += 1
                self.onEvent()
                self.open(retriesLeft: 20)
            } else {
                self.onEvent()
            }
        }
        src.setCancelHandler { Darwin.close(fd) }
        source = src
        src.resume()
        // The path may have changed between the event and the re-open.
        if retriesLeft < 10 { onEvent() }
    }
}
