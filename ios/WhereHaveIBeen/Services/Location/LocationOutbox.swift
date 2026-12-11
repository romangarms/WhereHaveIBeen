import Foundation

/// Messages waiting for the server, oldest first, kept on disk so a fix taken
/// offline or just before the app is suspended still gets uploaded. The file
/// uses the default protection class, so it stays writable while the phone is
/// locked after the first unlock.
actor LocationOutbox {
    private let url: URL
    private var messages: [OwnTracksMessage]?

    init(url: URL? = nil) {
        self.url = url ?? DiskCache.defaultDirectory(subdirectory: "outbox").appending(path: "locations.json")
    }

    var count: Int { loaded().count }

    var first: OwnTracksMessage? { loaded().first }

    func append(_ message: OwnTracksMessage) throws {
        var all = loaded()
        all.append(message)
        try persist(all)
    }

    func removeFirst() throws {
        var all = loaded()
        guard !all.isEmpty else { return }
        all.removeFirst()
        try persist(all)
    }

    func clear() {
        messages = []
        try? FileManager.default.removeItem(at: url)
    }

    private func loaded() -> [OwnTracksMessage] {
        if let messages { return messages }
        let decoded = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([OwnTracksMessage].self, from: $0) }
        messages = decoded ?? []
        return messages!
    }

    private func persist(_ all: [OwnTracksMessage]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(all).write(to: url, options: .atomic)
        messages = all
    }
}
