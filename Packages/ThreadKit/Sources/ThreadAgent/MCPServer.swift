import Foundation

/// A tool an AI app can call: its name, what it is for, and the shape of its
/// arguments as JSON Schema.
public struct AgentTool: Sendable {
    public let name: String
    public let description: String
    public let inputSchema: JSONValue
    /// It changes nothing, so an AI app may run several at once.
    public let onlyReads: Bool
}

/// What a tool hands back: JSON, and a picture when it draws one.
public struct ToolOutput: Sendable, Equatable {
    public var json: JSONValue
    public var jpeg: Data?
    public var isError = false

    public init(_ json: JSONValue, jpeg: Data? = nil) {
        self.json = json
        self.jpeg = jpeg
    }

    public static func error(_ message: String) -> ToolOutput {
        var output = ToolOutput(.string(message))
        output.isError = true
        return output
    }

    var result: JSONValue {
        var content: [JSONValue] = [["type": "text", "text": .string(json.string ?? json.text)]]
        if let jpeg { content.append(["type": "image", "data": .string(jpeg.base64EncodedString()), "mimeType": "image/jpeg"]) }
        return ["content": .array(content), "isError": .bool(isError)]
    }
}

/// A tool's refusal, said plainly so the AI can correct itself.
public struct AgentError: Error, Equatable, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// What one message needs.
public enum MCPMessage: Sendable, Equatable {
    /// A notification, or a reply the AI app sent: nothing to answer.
    case silent
    /// The whole reply, worked out without the app.
    case answered(Data)
    /// A tool call, which the app answers.
    case toolCall(id: JSONValue, name: String, arguments: JSONValue)
    /// The AI app no longer wants the answer to this call.
    case cancelled(JSONValue)
    /// The bridge's own: its AI app has gone.
    case goodbye
}

/// The Model Context Protocol's side of Thread: JSON-RPC 2.0 messages, one a
/// line, as MCP's stdio transport sends them. It keeps nothing between
/// messages, so every call can come on a connection of its own.
public struct MCPServer: Sendable {
    /// The versions of the protocol spoken, newest first.
    public static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static let goodbyeMethod = "notifications/thread/goodbye"

    let version: String
    let instructions: String
    let tools: [AgentTool]

    public init(version: String, instructions: String = AgentCatalog.instructions, tools: [AgentTool] = AgentCatalog.tools) {
        self.version = version
        self.instructions = instructions
        self.tools = tools
    }

    /// `line` answered as far as it can be without calling a tool: the
    /// handshake, pings and the tool list, which the bridge answers alone.
    public func answer(_ line: Data) -> MCPMessage {
        guard let message = try? JSONValue.parse(line), message.isObject else {
            return .answered(Self.reply(id: .null, error: -32700, "Parse error"))
        }
        guard let method = message["method"]?.string else { return .silent }
        let params = message["params"] ?? [:]
        guard let id = message["id"] else {
            switch method {
            case "notifications/cancelled": return params["requestId"].map(MCPMessage.cancelled) ?? .silent
            case Self.goodbyeMethod: return .goodbye
            default: return .silent
            }
        }
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.string
            let agreed = asked.flatMap { Self.protocolVersions.contains($0) ? $0 : nil } ?? Self.protocolVersions[0]
            return .answered(Self.reply(id: id, result: [
                "protocolVersion": .string(agreed),
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "thread", "title": "Thread", "version": .string(version)],
                "instructions": .string(instructions),
            ]))
        case "ping":
            return .answered(Self.reply(id: id, result: [:]))
        case "tools/list":
            return .answered(Self.reply(id: id, result: ["tools": .array(tools.map {
                ["name": .string($0.name), "description": .string($0.description), "inputSchema": $0.inputSchema,
                 "annotations": ["readOnlyHint": .bool($0.onlyReads), "openWorldHint": false]]
            })]))
        case "tools/call":
            guard let name = params["name"]?.string, tools.contains(where: { $0.name == name }) else {
                return .answered(Self.reply(id: id, error: -32602, "There is no tool called \(params["name"]?.string ?? "that")"))
            }
            return .toolCall(id: id, name: name, arguments: params["arguments"] ?? [:])
        default:
            return .answered(Self.reply(id: id, error: -32601, "Method not found: \(method)"))
        }
    }

    public static func reply(id: JSONValue, output: ToolOutput) -> Data { reply(id: id, result: output.result) }

    static func reply(id: JSONValue, result: JSONValue) -> Data {
        line(["jsonrpc": "2.0", "id": id, "result": result])
    }

    static func reply(id: JSONValue, error code: Int, _ message: String) -> Data {
        line(["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(code)), "message": .string(message)]])
    }

    static func line(_ value: JSONValue) -> Data { Data((value.text + "\n").utf8) }
}
