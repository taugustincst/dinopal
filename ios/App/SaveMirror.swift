import Foundation

/// A second copy of the game's saves, in the app's own storage.
/// iOS can clear a web view's storage when a device runs very low on space;
/// if that ever happens, bridge.js puts the saves back from this copy.
struct SaveMirror {
    let file: URL

    init(file: URL? = nil) {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.file = file ?? folder.appendingPathComponent("saves.json")
    }

    func read() -> String? {
        try? String(contentsOf: file, encoding: .utf8)
    }

    func write(_ json: String) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(json.utf8).write(to: file, options: .atomic)
    }
}
