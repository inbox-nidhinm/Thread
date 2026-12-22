import Foundation
import Synchronization

/// What an AI app starts to reach Thread (`Thread --mcp`): it passes tool
/// calls on and the replies back. It answers the handshake and the tool list
/// itself, as an AI app says hello in every session whether or not it ever
/// uses Thread. Each call is a connection of its own, closed once answered,
/// so between calls it holds nothing of Thread's and only waits for a line.
/// Calls go one at a time, in the order asked.
public final class AgentBridge: Sendable {
    private let path: String
    private let server: MCPServer
    private let isRunning: @Sendable () -> Bool
    private let openThread: @Sendable () -> Void
    /// How long to wait for Thread to start, and to answer.
    private let starting: TimeInterval, answering: TimeInterval
    private let output: Int32

    private struct State {
        var cancelled: [String] = []
        /// The call under way.
        var id: String?
        var fd: Int32?
        var lastCall: Date?
    }
    private let state = Mutex(State())
    private let writing = Mutex(())
    private let calls = DispatchQueue(label: "com.nidhin.thread.bridge")

    public init(path: String, server: MCPServer, output: Int32 = STDOUT_FILENO, starting: TimeInterval = 30, answering: TimeInterval = 120,
                isRunning: @escaping @Sendable () -> Bool, open: @escaping @Sendable () -> Void) {
        self.path = path
        self.server = server
        self.output = output
        self.starting = starting
        self.answering = answering
        self.isRunning = isRunning
        self.openThread = open
    }

    /// Runs until the AI app closes its end.
    public func run(input: Int32 = STDIN_FILENO) {
        var reader = LineReader(input)
        while let line = reader.next() {
            guard !line.allSatisfy({ $0 == 0x20 || $0 == 0x0D || $0 == 0x09 }) else { continue }
            take(line)
        }
        // Calls already asked for are let finish, but nothing waits long on
        // an AI app that has gone.
        let done = DispatchSemaphore(value: 0)
        calls.async { done.signal() }
        _ = done.wait(timeout: .now() + 10)
        sayGoodbye()
    }

    private func take(_ line: Data) {
        switch server.answer(line) {
        case .silent, .goodbye: break
        case .answered(let reply): write(reply)
        case .cancelled(let id):
            state.withLock {
                $0.cancelled = ($0.cancelled + [id.text]).suffix(64)
                if $0.id == id.text, let fd = $0.fd { shutdown(fd, SHUT_RDWR) }
            }
        case .toolCall(let id, let name, _):
            calls.async { [self] in
                let reply = call(line, id: id, name: name)
                if !state.withLock({ $0.cancelled.contains(id.text) }) { write(reply) }
            }
        }
    }

    /// One call, on one connection.
    private func call(_ line: Data, id: JSONValue, name: String) -> Data {
        func refusal(_ message: String) -> Data { MCPServer.reply(id: id, output: .error(message)) }
        guard !state.withLock({ $0.cancelled.contains(id.text) }) else { return Data() }
        let wasOpen = AgentSocket.connect(path)
        // Asking how things are is no reason to open Thread.
        if wasOpen == nil, name == "get_status", !isRunning() {
            return MCPServer.reply(id: id, output: ToolOutput(["running": false, "note": "Thread is not open. Any other tool opens it."]))
        }
        guard let fd = wasOpen ?? openAndConnect() else {
            return refusal("Thread is not answering. In Thread, Settings > AI apps > Let AI apps use Thread must be on.")
        }
        state.withLock { $0.id = id.text; $0.fd = fd; $0.lastCall = Date() }
        defer {
            state.withLock { $0.id = nil; $0.fd = nil; $0.lastCall = Date() }
            close(fd)
        }
        guard AgentSocket.write(line + [0x0A], to: fd) else { return refusal("Thread closed before it was asked. Try again.") }
        var reader = LineReader(fd, patience: answering)
        if let reply = reader.next() { return reply + [0x0A] }
        return refusal(reader.ranOut ? "Thread took too long to answer. It may still be working: get_status says."
                       : "Thread closed before answering. Try again: it will be opened.")
    }

    /// Opens Thread in the background and waits for it, or, when it is open
    /// already, only a moment: it is starting, or AI apps are off in it.
    private func openAndConnect() -> Int32? {
        let running = isRunning()
        if !running { openThread() }
        let until = Date().addingTimeInterval(running ? min(3, starting) : starting)
        while Date() < until {
            usleep(50_000)
            if let fd = AgentSocket.connect(path) { return fd }
        }
        return nil
    }

    /// Tells Thread its AI app has gone, if it was at work just now, so the
    /// mark beside the project's name goes at once.
    private func sayGoodbye() {
        guard let last = state.withLock({ $0.lastCall }), Date().timeIntervalSince(last) < AgentPresenceRest.seconds,
              let fd = AgentSocket.connect(path) else { return }
        AgentSocket.write(MCPServer.line(["jsonrpc": "2.0", "method": .string(MCPServer.goodbyeMethod)]), to: fd)
        // Closed by Thread once read.
        var reader = LineReader(fd, patience: 1)
        _ = reader.next()
        close(fd)
    }

    private func write(_ data: Data) {
        guard !data.isEmpty else { return }
        writing.withLock { _ in _ = AgentSocket.write(data, to: output) }
    }
}

/// How long after its last call an AI app still counts as working: the gap
/// between calls while it thinks is mostly well under this. MCP says nothing
/// of when an agent's turn ends, so the quiet stands in for it.
public enum AgentPresenceRest {
    public static let seconds: TimeInterval = 30
}

/// Lines from a file or a socket, without their newlines.
struct LineReader {
    private let fd: Int32
    private let patience: TimeInterval?
    private var buffer = Data()
    /// The last read waited out its patience.
    private(set) var ranOut = false

    init(_ fd: Int32, patience: TimeInterval? = nil) {
        self.fd = fd
        self.patience = patience
    }

    /// Nil at the end.
    mutating func next() -> Data? {
        let until = patience.map { Date().addingTimeInterval($0) }
        var searched = 0
        while true {
            if let newline = buffer[(buffer.startIndex + searched)...].firstIndex(of: 0x0A) {
                let line = Data(buffer[..<newline])
                buffer = Data(buffer[(newline + 1)...])
                return line
            }
            searched = buffer.count
            if let until {
                var wait = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let left = until.timeIntervalSinceNow
                guard left > 0 else { ranOut = true; return nil }
                let ready = poll(&wait, 1, Int32(left * 1000) + 1)
                if ready < 0, errno == EINTR { continue }
                guard ready != 0 else { ranOut = true; return nil }
            }
            var chunk = [UInt8](repeating: 0, count: 65_536)
            let n = read(fd, &chunk, chunk.count)
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return nil }
            buffer.append(contentsOf: chunk[0..<n])
        }
    }
}
