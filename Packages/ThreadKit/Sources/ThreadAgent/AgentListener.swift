import Foundation

/// Thread's end of the socket. A connection carries one message: it is read,
/// answered and closed, so between calls nothing is open and nothing runs.
/// Reading and writing are on a queue of its own; only the answering is the
/// app's.
public final class AgentListener: @unchecked Sendable {
    /// The reply to a line from the process given, or nil for none.
    public typealias Answer = @Sendable (Data, pid_t) async -> Data?

    /// How long a connection may say nothing before it is closed.
    private let silence: TimeInterval
    /// The longest message taken: far more than any call needs.
    private static let longest = 16 << 20

    private let path: String
    private let answer: Answer
    private let queue = DispatchQueue(label: "com.nidhin.thread.agent", qos: .userInitiated)
    // All below are used on the queue alone.
    private var fd: Int32 = -1
    private var accepting: DispatchSourceRead?
    private var open: [Int32: Connection] = [:]

    private final class Connection: @unchecked Sendable {
        var buffer = Data()
        let reading: DispatchSourceRead
        var isAnswering = false
        init(_ reading: DispatchSourceRead) { self.reading = reading }
    }

    public init(path: String, silence: TimeInterval = 10, answer: @escaping Answer) {
        self.path = path
        self.silence = silence
        self.answer = answer
    }

    /// How many connections are open this moment.
    public var connections: Int { queue.sync { open.count } }

    /// False when it cannot listen: another copy of Thread already does.
    public func start() -> Bool {
        queue.sync {
            guard fd < 0 else { return true }
            try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                     withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if let other = AgentSocket.connect(path) {
                close(other)
                return false
            }
            unlink(path)  // left by one that stopped short
            let made = socket(AF_UNIX, SOCK_STREAM, 0)
            guard made >= 0 else { return false }
            // Only this user can connect.
            guard AgentSocket.withAddress(path, { bind(made, $0, $1) == 0 }) == true, chmod(path, 0o600) == 0, listen(made, 16) == 0 else {
                close(made)
                return false
            }
            fd = made
            let source = DispatchSource.makeReadSource(fileDescriptor: made, queue: queue)
            source.setEventHandler { [weak self] in self?.accept() }
            source.setCancelHandler { close(made) }
            source.resume()
            accepting = source
            return true
        }
    }

    public func stop() {
        queue.sync {
            guard fd >= 0 else { return }
            accepting?.cancel()
            accepting = nil
            fd = -1
            unlink(path)
            for client in Array(open.keys) { end(client) }
        }
    }

    private func accept() {
        let client = Darwin.accept(fd, nil, nil)
        guard client >= 0 else { return }
        AgentSocket.prepare(client)
        let source = DispatchSource.makeReadSource(fileDescriptor: client, queue: queue)
        let connection = Connection(source)
        source.setEventHandler { [weak self] in self?.read(client) }
        source.setCancelHandler { close(client) }
        open[client] = connection
        source.resume()
        queue.asyncAfter(deadline: .now() + silence) { [weak self, weak connection] in
            guard let self, let connection, open[client] === connection, !connection.isAnswering else { return }
            end(client)
        }
    }

    private func end(_ client: Int32) {
        open.removeValue(forKey: client)?.reading.cancel()
    }

    private func read(_ client: Int32) {
        guard let connection = open[client] else { return }
        var chunk = [UInt8](repeating: 0, count: 65_536)
        let n = Darwin.read(client, &chunk, chunk.count)
        // Its end closed: a caller that gave up. What it asked for goes on.
        guard n > 0 else { return end(client) }
        guard !connection.isAnswering else { return }
        connection.buffer.append(contentsOf: chunk[0..<n])
        guard let newline = connection.buffer.firstIndex(of: 0x0A) else {
            if connection.buffer.count > Self.longest { end(client) }
            return
        }
        connection.isAnswering = true
        let line = connection.buffer[..<newline], peer = AgentSocket.peer(of: client)
        let answer = self.answer
        Task { [weak self] in
            let reply = await answer(Data(line), peer)
            self?.queue.async { [weak self] in
                guard let self, open[client] === connection else { return }
                if let reply { AgentSocket.write(reply, to: client) }
                end(client)
            }
        }
    }
}
