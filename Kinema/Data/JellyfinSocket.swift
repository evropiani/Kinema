import Foundation

/**
 * The server's WebSocket, signed in as this device. SyncPlay's commands and
 * news about the group arrive here. Keeps itself alive as the server asks
 * (ForceKeepAlive) and says when it opens and when it drops.
 */
@MainActor
final class JellyfinSocket {
    var onMessage: ((SocketMessage) -> Void)?
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?

    private(set) var isOpen = false
    var isConnecting: Bool { task != nil && !isOpen }

    private var task: URLSessionWebSocketTask?
    private var keepAliveTask: Task<Void, Never>?
    private let session = URLSession(configuration: .default)

    func connect(_ client: JellyfinClient) {
        close()
        guard let url = client.socketURL() else { return }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(client.authorization, forHTTPHeaderField: "Authorization")
        let task = session.webSocketTask(with: request)
        self.task = task
        task.resume()
        listen(task)
        // The pong is the first sign the connection is up.
        task.sendPing { [weak self] error in
            Task { @MainActor in
                guard let self, self.task === task else { return }
                if error == nil { self.opened() } else { self.dropped(task) }
            }
        }
    }

    func close() {
        keepAliveTask?.cancel()
        keepAliveTask = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        isOpen = false
    }

    /** Wait until the socket is open (or [timeout] seconds pass). */
    func waitUntilOpen(timeout: Double = 8) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !isOpen && Date() < deadline && task != nil {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return isOpen
    }

    private func opened() {
        guard !isOpen else { return }
        isOpen = true
        startKeepAlive(every: 30)
        onOpen?()
    }

    private func dropped(_ task: URLSessionWebSocketTask) {
        guard self.task === task else { return }
        keepAliveTask?.cancel()
        keepAliveTask = nil
        self.task = nil
        isOpen = false
        onClose?()
    }

    private func listen(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.task === task else { return }
                switch result {
                case .success(let message):
                    var data: Data?
                    switch message {
                    case .string(let text): data = Data(text.utf8)
                    case .data(let bytes): data = bytes
                    @unknown default: data = nil
                    }
                    if !self.isOpen { self.opened() }
                    if let data, let parsed = SocketMessage.parse(data) { self.handle(parsed) }
                    self.listen(task)
                case .failure:
                    self.dropped(task)
                }
            }
        }
    }

    private func handle(_ message: SocketMessage) {
        if case .forceKeepAlive(let seconds) = message {
            startKeepAlive(every: max(5, Double(seconds) / 2))
        }
        onMessage?(message)
    }

    private func startKeepAlive(every seconds: Double) {
        keepAliveTask?.cancel()
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.task?.send(.string(SocketMessage.keepAliveText)) { _ in }
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
        }
    }
}
