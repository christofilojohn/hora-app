import Foundation

/// The last context from the iPhone, kept in the watch's own App Group container so the
/// watch app starts with it and its complications can draw it. (The watch and the phone
/// never share a container: this one lives on the watch only.)
nonisolated enum WatchContextFile {
    static let fileName = "watch-context.json"

    static var url: URL? { SharedContainer.directory()?.appendingPathComponent(fileName) }

    static func load(from url: URL? = url) -> WatchContext? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return WatchWire.decode(WatchContext.self, from: data)
    }

    static func save(_ context: WatchContext, to url: URL? = url) {
        guard let url, let data = WatchWire.encode(context) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
