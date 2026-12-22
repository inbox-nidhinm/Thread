import Foundation
import Synchronization
import Testing
@testable import ThreadAgent

/// The bridge an AI app starts, and Thread's end of the socket, together.
@Suite(.serialized)
struct ConnectionTests {
    /// A bridge fed lines as an AI app would, on a thread of its own.
    private final class App: @unchecked Sendable {
        let input = Pipe(), output = Pipe()
        private var reader: LineReader
        private let ended = DispatchSemaphore(value: 0)

        init(path: String, running: Bool = true, answering: TimeInterval = 5, open: @escaping @Sendable () -> Void = {}) {
            reader = LineReader(output.fileHandleForReading.fileDescriptor, patience: 5)
            let bridge = AgentBridge(path: path, server: MCPServer(version: "1"), output: output.fileHandleForWriting.fileDescriptor,
                                     starting: 1, answering: answering, isRunning: { running }, open: open)
            let input = self.input.fileHandleForReading.fileDescriptor
            Thread.detachNewThread { [ended] in
                bridge.run(input: input)
                ended.signal()
            }
        }

        func send(_ line: String) { input.fileHandleForWriting.write(Data((line + "\n").utf8)) }
        func call(_ tool: String, id: Int = 1) { send(#"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"\#(tool)","arguments":{}}}"#) }
        func reply() -> JSONValue? { reader.next().flatMap { try? JSONValue.parse($0) } }
        func leave() -> Bool {
            try? input.fileHandleForWriting.close()
            return ended.wait(timeout: .now() + 5) == .success
        }
    }

    private let path = NSTemporaryDirectory() + "t\(UInt32.random(in: 0...(.max))).sock"

    private func listener(silence: TimeInterval = 10, _ answer: @escaping @Sendable (MCPMessage) async -> ToolOutput?) -> AgentListener {
        let server = MCPServer(version: "1")
        return AgentListener(path: path, silence: silence) { line, _ in
            let message = server.answer(line)
            guard case .toolCall(let id, _, _) = message else { _ = await answer(message); return nil }
            return await answer(message).map { MCPServer.reply(id: id, output: $0) }
        }
    }

    @Test func aHandshakeNeedsNoThread() throws {
        let app = App(path: path, running: false)
        app.send(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)
        #expect(app.reply()?["result"]?["protocolVersion"]?.string == "2025-06-18")
        app.send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        app.send(#"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#)
        let list = try #require(app.reply())
        #expect(list["id"]?.string == "a" && list["result"]?["tools"]?.array?.count == AgentCatalog.tools.count)
        print("tool list: \(list.text.utf8.count) bytes, instructions: \(AgentCatalog.instructions.utf8.count) bytes")
        app.call("get_status")
        #expect(app.reply()?["result"]?["content"]?.array?[0]["text"]?.string?.contains(#""running":false"#) == true)
        app.send("not json")
        #expect(app.reply()?["error"]?["code"]?.number == -32700)
        #expect(app.leave())
    }

    /// The point of it: a call is quick, and nothing stays open after.
    @Test func nothingIsHeldBetweenCalls() throws {
        let listener = listener { _ in ToolOutput(["ok": true]) }
        #expect(listener.start())
        defer { listener.stop() }
        let app = App(path: path), clock = ContinuousClock()
        var took: [Duration] = []
        for i in 1...200 {
            took.append(clock.measure {
                app.call("get_status", id: i)
                #expect(app.reply()?["id"]?.number == Double(i))
            })
            if i % 50 == 0 {
                usleep(5_000)
                #expect(listener.connections == 0)
            }
        }
        took.sort()
        print("a call there and back: median \(took[100]), slowest \(took[199])")
        #expect(took[100] < .milliseconds(20))
        #expect(app.leave())
        usleep(20_000)
        #expect(listener.connections == 0)
    }

    @Test func callsAreAnsweredInOrder() throws {
        let seen = Mutex<[String]>([])
        let listener = listener { message in
            guard case .toolCall(let id, _, _) = message else { return nil }
            if id.number == 1 { try? await Task.sleep(for: .milliseconds(80)) }
            seen.withLock { $0.append(id.text) }
            return ToolOutput(["ok": true])
        }
        #expect(listener.start())
        defer { listener.stop() }
        let app = App(path: path)
        for i in 1...5 { app.call("undo", id: i) }
        app.send(#"{"jsonrpc":"2.0","id":99,"method":"ping"}"#)
        #expect(app.reply()?["id"]?.number == 99)  // not kept waiting
        for i in 1...5 { #expect(app.reply()?["id"]?.number == Double(i)) }
        #expect(seen.withLock { $0 } == ["1", "2", "3", "4", "5"])
        #expect(app.leave())
    }

    @Test func aCancelledCallLetsGoAtOnce() throws {
        let listener = listener { message in
            guard case .toolCall(let id, _, _) = message else { return nil }
            if id.number == 1 { try? await Task.sleep(for: .seconds(3)) }
            return ToolOutput(["ok": true])
        }
        #expect(listener.start())
        defer { listener.stop() }
        let app = App(path: path)
        app.call("export", id: 1)
        usleep(100_000)
        #expect(listener.connections == 1)
        app.send(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#)
        app.call("get_status", id: 2)
        #expect(app.reply()?["id"]?.number == 2)
        usleep(20_000)
        #expect(listener.connections == 0)
        #expect(app.leave())
    }

    @Test func leavingSaysGoodbyeOnlyAfterWork() throws {
        let goodbyes = Mutex(0)
        let listener = listener { message in
            if message == .goodbye { goodbyes.withLock { $0 += 1 } }
            return ToolOutput(["ok": true])
        }
        #expect(listener.start())
        defer { listener.stop() }
        let idle = App(path: path)
        idle.send(#"{"jsonrpc":"2.0","id":0,"method":"ping"}"#)
        _ = idle.reply()
        #expect(idle.leave())
        #expect(goodbyes.withLock { $0 } == 0)
        let worked = App(path: path)
        worked.call("get_status")
        _ = worked.reply()
        #expect(worked.leave())
        #expect(goodbyes.withLock { $0 } == 1)
    }

    @Test func threadIsOpenedForACall() throws {
        let listener = listener { _ in ToolOutput(["ok": true]) }
        let opened = Mutex(0)
        let app = App(path: path, running: false) {
            opened.withLock { $0 += 1 }
            _ = listener.start()
        }
        defer { listener.stop() }
        app.call("get_project")
        #expect(app.reply()?["result"]?["isError"]?.bool == false)
        #expect(opened.withLock { $0 } == 1)
        #expect(app.leave())
    }

    @Test func aStuckThreadIsNotWaitedOnForEver() throws {
        let listener = listener { _ in
            try? await Task.sleep(for: .seconds(2))
            return ToolOutput(["ok": true])
        }
        #expect(listener.start())
        defer { listener.stop() }
        let app = App(path: path, answering: 0.3)
        app.call("get_project")
        #expect(app.reply()?["result"]?["isError"]?.bool == true)
        #expect(app.leave())
    }

    @Test func aSilentConnectionIsClosedAndASecondThreadKeepsOff() throws {
        let first = listener(silence: 0.2) { _ in nil }, second = listener { _ in nil }
        #expect(first.start())
        #expect(!second.start())
        let fd = try #require(AgentSocket.connect(path))
        usleep(50_000)
        #expect(first.connections == 1)
        usleep(400_000)
        #expect(first.connections == 0)
        close(fd)
        first.stop()
        #expect(second.start())
        let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        second.stop()
        #expect(AgentSocket.connect(path) == nil)
    }
}
