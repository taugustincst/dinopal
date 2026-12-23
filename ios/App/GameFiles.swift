import WebKit

/// Serves the game's files, packed in the app as www/, at game://app/...
/// A real origin (rather than file://) is what lets localStorage and IndexedDB
/// keep the player's progress between launches. Nothing touches the network.
final class GameFiles: NSObject, WKURLSchemeHandler {
    static let scheme = "game"
    static let start = URL(string: "game://app/index.html")!

    /// Files the page asked for that the app does not carry. Tests expect none.
    private(set) var missing: [String] = []

    private let root = Bundle.main.bundleURL.appendingPathComponent("www", isDirectory: true).standardizedFileURL

    private static let types = [
        "html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "mjs": "text/javascript; charset=utf-8",
        "css": "text/css; charset=utf-8", "json": "application/json", "webmanifest": "application/manifest+json",
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "svg": "image/svg+xml", "webp": "image/webp",
        "gif": "image/gif", "ico": "image/x-icon", "woff": "font/woff", "woff2": "font/woff2", "ttf": "font/ttf",
        "mp3": "audio/mpeg", "m4a": "audio/mp4", "ogg": "audio/ogg", "wav": "audio/wav", "txt": "text/plain; charset=utf-8"
    ]

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        var path = url.path
        if path.isEmpty || path.hasSuffix("/") { path += "/index.html" }
        let file = root.appendingPathComponent(path).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/"), let data = try? Data(contentsOf: file) else {
            missing.append(path)
            print("GAME_MISSING \(path)")
            respond(task, url, 404, "text/plain; charset=utf-8", Data("Not found".utf8))
            return
        }
        respond(task, url, 200, Self.types[file.pathExtension.lowercased()] ?? "application/octet-stream", data)
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    private func respond(_ task: WKURLSchemeTask, _ url: URL, _ status: Int, _ type: String, _ data: Data) {
        let headers = ["Content-Type": type, "Content-Length": String(data.count), "Cache-Control": "no-store"]
        task.didReceive(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!)
        task.didReceive(data)
        task.didFinish()
    }
}
