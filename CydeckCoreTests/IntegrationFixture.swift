import Darwin
import Foundation
import Testing
@testable import CydeckCore

typealias ProbeObject = [String: Any]

private final class CoreTestBundleAnchor {}

func locateCydeckBinary() throws -> URL {
    let candidates = [
        Bundle(for: CoreTestBundleAnchor.self).bundleURL.deletingLastPathComponent().appendingPathComponent("cydeck"),
        URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("cydeck")
    ]
    if let match = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) {
        return match
    }
    try #require(false, "Missing cydeck product at \(candidates.map(\.path).joined(separator: " or "))")
    return candidates[0]
}

struct IntegrationFixture {
    let cli: URL
    let home = TestTemp.dir()

    init() throws {
        cli = try locateCydeckBinary()
    }
}

struct ProbeFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) { self.description = description }
}

extension Dictionary where Key == String, Value == Any {
    func field<T>(_ key: String, _ type: T.Type) throws -> T {
        guard let value = self[key] as? T else {
            throw ProbeFailure("Missing or invalid \(key); expected \(type)")
        }
        return value
    }
}

func probeObject(_ bytes: Data) throws -> ProbeObject {
    guard let result = try JSONSerialization.jsonObject(with: bytes) as? ProbeObject else {
        throw ProbeFailure("Expected a JSON object")
    }
    return result
}

func filePermissions(_ url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
}

/// One interactive subprocess. Consume stdout up to a newline without reading past a deadline.
final class ProbeChild {
    let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var pending = Data()
    private let exit: Task<Void, Never>
    var pid: Int32 { process.processIdentifier }

    init(_ executable: URL, _ arguments: [String], home: URL? = nil, discardOutput: Bool = false,
         onExit: @escaping @Sendable () -> Void = {}) throws {
        process.executableURL = executable
        process.arguments = arguments
        if let home {
            var environment = ProcessInfo.processInfo.environment
            environment["CYDECK_HOME"] = home.path
            process.environment = environment
        }
        process.standardInput = input
        process.standardOutput = discardOutput ? FileHandle.nullDevice as Any : output
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let (running, end) = AsyncStream<Void>.makeStream()
        exit = Task { for await _ in running {} }
        process.terminationHandler = { _ in onExit(); end.finish() }
        do { try process.run() } catch { end.finish(); throw error }
    }

    deinit {
        closeInput()
        if process.isRunning {
            _ = kill(pid, SIGKILL)
            process.waitForExit()
        }
    }

    func send(_ data: Data) throws { try input.fileHandleForWriting.write(contentsOf: data) }
    func closeInput() { try? input.fileHandleForWriting.close() }
    func signal(_ number: Int32) { if process.isRunning { _ = kill(pid, number) } }

    @discardableResult
    func wait(_ seconds: TimeInterval) async throws -> Int32 {
        await CydeckCore.wait(for: [exit], atMost: seconds)
        guard !process.isRunning else {
            throw ProbeFailure("Timed out waiting for PID \(pid) (\(process.arguments ?? []))")
        }
        return process.terminationStatus
    }

    func readLine(timeout: TimeInterval = 12) async throws -> Data {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while true {
            if let newline = pending.firstIndex(of: 10) {
                let line = Data(pending[..<newline])
                pending.removeSubrange(...newline)
                return line
            }
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw ProbeFailure("Timed out reading from PID \(pid)") }
            let handle = output.fileHandleForReading
            let ready = Task { await Descriptor.readable(handle.fileDescriptor) }
            let limit = Task {
                try await Task.sleep(for: .seconds(remaining))
                ready.cancel()
            }
            defer { limit.cancel() }
            guard await ready.value else { throw ProbeFailure("No response from PID \(pid)") }
            let bytes = handle.availableData
            guard !bytes.isEmpty else { throw ProbeFailure("Unexpected EOF from PID \(pid)") }
            pending.append(bytes)
        }
    }

    /// Only call after wait when the child writes a small, bounded final result.
    func remainingOutput() throws -> Data {
        pending + (try output.fileHandleForReading.readToEnd() ?? Data())
    }
}

final class ProbeSession {
    let child: ProbeChild
    private var id = 0
    private(set) var lastWireBytes = 0

    init(_ fixture: IntegrationFixture, client: String, name: String? = nil) async throws {
        let args = ["mcp"] + (name.map { ["--name", $0] } ?? [])
        child = try ProbeChild(fixture.cli, args, home: fixture.home)
        _ = try await request("initialize", ["protocolVersion": "2025-06-18", "capabilities": ProbeObject(),
                                       "clientInfo": ["name": client, "version": "1"]])
        try child.send(Data("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}\n".utf8))
    }

    func close() async throws {
        child.closeInput()
        try #require(try await child.wait(5) == 0, "MCP server exit")
    }

    func request(_ method: String, _ params: ProbeObject = [:]) async throws -> ProbeObject {
        id += 1
        let message: ProbeObject = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        var line = try JSONSerialization.data(withJSONObject: message)
        line.append(10)
        try child.send(line)
        let bytes = try await child.readLine()
        lastWireBytes = bytes.count + 1
        let response = try probeObject(bytes)
        try #require(response["id"] as? Int == id, "Unexpected response to \(method) (id \(id))")
        return try response.field("result", ProbeObject.self)
    }

    func schemas() async throws -> [String: ProbeObject] {
        let tools = try await request("tools/list").field("tools", [ProbeObject].self)
        var schemas: [String: ProbeObject] = [:]
        for tool in tools {
            let name = try tool.field("name", String.self)
            let schema = try tool.field("inputSchema", ProbeObject.self)
            schemas[name] = try schema.field("properties", ProbeObject.self)
        }
        return schemas
    }

    func result(_ tool: String, _ args: ProbeObject) async throws -> ProbeObject {
        try await request("tools/call", ["name": tool, "arguments": args])
    }

    func rejected(_ tool: String, _ args: ProbeObject) async throws {
        let result = try await result(tool, args)
        try #require(result["isError"] as? Bool == true, "Expected rejection of \(tool) \(args)")
    }

    func content(_ tool: String, _ args: ProbeObject, verifyText: Bool = false) async throws -> ProbeObject {
        let result = try await result(tool, args)
        try #require(result["isError"] as? Bool == false, "Tool failed: \(tool) \(args): \(result)")
        let structured = try result.field("structuredContent", ProbeObject.self)
        if verifyText {
            let items = try result.field("content", [ProbeObject].self)
            guard let text = items.first?["text"] as? String, let line = text.split(separator: "\n").last else {
                throw ProbeFailure("Missing MCP text for \(tool)")
            }
            let bytes = Data(line.utf8)
            try #require(bytes.count <= 4096, "\(tool) exceeded the structured text budget")
            let parsed = try probeObject(bytes)
            try #require(NSDictionary(dictionary: structured).isEqual(to: parsed), "Mismatched MCP text and content")
        }
        return structured
    }
}
