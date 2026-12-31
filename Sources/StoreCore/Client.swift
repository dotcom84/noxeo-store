import Foundation
import Network

public struct Client: Sendable {
    public static let maximumIndex = 16 * 1024 * 1024
    let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    static func checkURL(_ url: URL) throws {
        #if DEBUG
        if url.scheme == "http", url.host() == "127.0.0.1" { return }
        #endif
        guard url.scheme == "https" else { throw StoreError.insecureURL }
    }

    static func checkResponse(_ response: URLResponse) throws {
        if let url = response.url { try checkURL(url) }  // after redirects
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw StoreError.badResponse(code) }
    }

    public func fetch(_ url: URL) async throws -> Data {
        try Self.checkURL(url)
        do {
            let (data, response) = try await session.data(from: url)
            try Self.checkResponse(response)
            guard data.count <= Self.maximumIndex else { throw StoreError.tooLarge }
            return data
        } catch let error as URLError where error.code != .cancelled {
            throw await Self.reason(error, url)
        }
    }

    /// Live check for the "add repo" sheet.
    public func inspect(_ address: RepoAddress, known: [Repo]) async throws -> Inspection {
        let (index, key) = try Envelope.open(try await fetch(address.url), expectedKey: address.key)
        if let repo = known.first(where: { $0.key == key }) { throw StoreError.alreadyAdded(repo.name) }
        return Inspection(repo: Repo(url: address.url, key: key, name: index.name), index: index)
    }

    /// `minimumSequence`: the newest state seen so far.
    public func index(of repo: Repo, minimumSequence: Int = 0) async throws -> RepoIndex {
        let index = try Envelope.open(try await fetch(repo.url), expectedKey: repo.key).index
        guard index.sequence >= minimumSequence else { throw StoreError.outdatedIndex }
        return index
    }

    /// Many self-hosted repos resolve to a private address at home. macOS then blocks the request until the user
    /// allows local network access, and URLSession only reports "offline". NWConnection knows the real reason.
    static func reason(_ error: URLError, _ url: URL) async -> StoreError {
        guard [.notConnectedToInternet, .cannotConnectToHost, .timedOut].contains(error.code), let host = url.host(),
              let port = NWEndpoint.Port(rawValue: UInt16(url.port ?? 443)) else { return .unreachable }
        let connection = NWConnection(host: .init(host), port: port, using: .tcp)
        defer { connection.cancel() }
        connection.start(queue: .global())
        for _ in 0..<20 {
            if connection.currentPath?.unsatisfiedReason == .localNetworkDenied { return .localNetworkDenied }
            if connection.state == .ready { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return .unreachable
    }

    func download(_ url: URL, size: Int64, to target: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try Self.checkURL(url)
        let watcher = Watcher(size: size, progress: progress)
        let file: URL, response: URLResponse
        do {
            (file, response) = try await session.download(from: url, delegate: watcher)
        } catch let error as URLError {
            if watcher.exceeded { throw StoreError.tooLarge }
            if error.code == .cancelled { throw CancellationError() }
            throw await Self.reason(error, url)
        }
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.checkResponse(response)
        try FileManager.default.moveItem(at: file, to: target)
    }
}

private final class Watcher: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let size: Int64
    let progress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var tooBig = false
    private var observation: NSKeyValueObservation?
    var exceeded: Bool { lock.withLock { tooBig } }

    init(size: Int64, progress: @escaping @Sendable (Double) -> Void) { (self.size, self.progress) = (size, progress) }

    /// The async download API does not call didWriteData; the task's own counters still move.
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.observe(\.countOfBytesReceived) { [weak self] task, _ in
            guard let self else { return }
            if task.countOfBytesReceived > size {
                lock.withLock { tooBig = true }
                task.cancel()
            } else {
                progress(Double(task.countOfBytesReceived) / Double(size))
            }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
