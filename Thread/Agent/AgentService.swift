import AppKit
import Observation
import ThreadAgent

/// Thread's side of AI apps: listens while Settings allows it, and runs each
/// call's tool on the main thread, where projects live. A call is a
/// connection of its own, gone once answered, so an AI app that is idle, or
/// done, costs Thread nothing.
@MainActor
final class AgentService {
    static let shared = AgentService()

    private var listener: AgentListener?
    private let agent = ThreadAgent(host: AppAgentHost())
    private let server = MCPServer(version: VersionHistory.version)

    /// Starts or stops as Settings says. Called again as Thread comes to the
    /// front: another copy of it may have been listening, and quit since.
    func update() {
        guard AppSettings.shared.allowsAgents else { return stop() }
        guard listener == nil else { return }
        let made = AgentListener(path: AgentSocket.path(for: Bundle.main.bundleIdentifier ?? "com.nidhin.thread")) { [weak self] line, peer in
            await self?.answer(line, from: peer)
        }
        if made.start() { listener = made }
    }

    func stop() {
        listener?.stop()
        listener = nil
        AgentPresence.shared.clear()
    }

    private func answer(_ line: Data, from peer: pid_t) async -> Data? {
        switch server.answer(line) {
        case .answered(let reply): return reply
        case .goodbye: AgentPresence.shared.left(peer)
        case .silent, .cancelled: break
        case .toolCall(let id, let name, let arguments):
            // Behind other windows macOS would let Thread doze mid-call.
            let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "An AI app is working")
            defer { ProcessInfo.processInfo.endActivity(awake) }
            AgentPresence.shared.began(peer, on: agent.editor(for: arguments))
            let output = await agent.call(name, arguments)
            // The project a call opened is the one worked on.
            AgentPresence.shared.ended(peer, on: name == "open_project" || name == "new_project" ? agent.editor(for: [:]) : nil)
            return MCPServer.reply(id: id, output: output)
        }
        return nil
    }
}

/// Which projects an AI app is at work on, for the mark beside their names
/// (`AgentMark`). Working means a call is being answered, or was within the
/// last `AgentPresenceRest.seconds`; it ends at once when the AI app goes.
@MainActor @Observable
final class AgentPresence {
    static let shared = AgentPresence()

    /// By project, the AI apps at work on it.
    private var working: [ObjectIdentifier: Set<pid_t>] = [:]

    private struct Visit {
        var project: ObjectIdentifier?
        var calls = 0
        var ending: Task<Void, Never>?
    }
    @ObservationIgnored private var visits: [pid_t: Visit] = [:]

    func isWorking(on editor: EditorModel) -> Bool { working[ObjectIdentifier(editor)]?.isEmpty == false }

    func began(_ peer: pid_t, on editor: (any AgentEditor)?) {
        var visit = visits[peer] ?? Visit()
        visit.calls += 1
        visit.ending?.cancel()
        visit.ending = nil
        visits[peer] = visit
        if let editor { move(peer, to: ObjectIdentifier(editor)) }
    }

    func ended(_ peer: pid_t, on editor: (any AgentEditor)?) {
        if let editor { move(peer, to: ObjectIdentifier(editor)) }
        guard var visit = visits[peer] else { return }
        visit.calls = max(visit.calls - 1, 0)
        if visit.calls == 0 {
            visit.ending = Task { [weak self] in
                try? await Task.sleep(for: .seconds(AgentPresenceRest.seconds))
                if !Task.isCancelled { self?.left(peer) }
            }
        }
        visits[peer] = visit
    }

    func left(_ peer: pid_t) {
        move(peer, to: nil)
        visits.removeValue(forKey: peer)?.ending?.cancel()
    }

    func clear() {
        for peer in Array(visits.keys) { left(peer) }
    }

    private func move(_ peer: pid_t, to project: ObjectIdentifier?) {
        let old = visits[peer]?.project
        guard old != project else { return }
        if let old {
            working[old]?.remove(peer)
            if working[old]?.isEmpty == true { working[old] = nil }
        }
        if let project { working[project, default: []].insert(peer) }
        visits[peer]?.project = project
    }
}

/// `Thread --mcp`, what an AI app starts: Thread's own program without its
/// windows, passing calls to the Thread that is running (`AgentBridge`).
enum AgentCommand {
    static let argument = "--mcp"

    /// The line that adds Thread to Claude Code.
    static var claude: String {
        let program = Bundle.main.executablePath ?? "/Applications/Thread.app/Contents/MacOS/Thread"
        return "claude mcp add --scope user thread -- '\(program.replacingOccurrences(of: "'", with: "'\\''"))' \(argument)"
    }

    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let id = Bundle.main.bundleIdentifier ?? "com.nidhin.thread", app = Bundle.main.bundlePath
        AgentBridge(path: AgentSocket.path(for: id), server: MCPServer(version: VersionHistory.version), isRunning: {
            !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
        }, open: {
            // Behind what the person is doing.
            let open = Process()
            open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            open.arguments = ["-g", app]
            try? open.run()
            open.waitUntilExit()
        }).run()
        exit(0)
    }
}
