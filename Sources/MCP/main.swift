import Foundation
import Darwin

private let tools = AgentCatalog.tools

private func json(_ value: Any) -> Data? {
    guard JSONSerialization.isValidJSONObject(value) else { return nil }
    return try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
}

private func respond(_ value: [String: Any]) {
    // stdout can contain both the text and structured encoding of a valid socket response.
    // Never drop a JSON-RPC reply just because those encodings together exceed 64 KiB.
    guard let data = json(value) else { return }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data([10]))
}

private func error(_ id: Any, _ code: Int, _ message: String) -> [String: Any] {
    ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
}

private func appCall(_ name: String, _ arguments: [String: Any]) throws -> [String: Any] {
    let path = try AgentWire.path()
    let fd = try AgentWire.socket()
    defer { Darwin.close(fd) }
    var address = AgentWire.address(path)
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 }
    }
    guard connected else { throw AgentWireError.message("Abra o Dante Live e ative MCP local em Preferências.") }
    guard let request = json(["tool": name, "arguments": arguments]) else { throw AgentWireError.message("Argumentos inválidos.") }
    try AgentWire.writeLine(request, to: fd)
    let response = try AgentWire.readLine(fd)
    guard let parsed = try JSONSerialization.jsonObject(with: response) as? [String: Any] else {
        throw AgentWireError.message("Resposta inválida do Dante Live.")
    }
    guard parsed["ok"] as? Bool == true else { throw AgentWireError.message(parsed["error"] as? String ?? "Edição recusada pelo Dante Live.") }
    return parsed["data"] as? [String: Any] ?? [:]
}

private func inputLine() -> Data? {
    var data = Data()
    while data.count < AgentWire.maxMessage {
        let byte = fgetc(stdin)
        if byte == EOF { return nil }
        if byte == 10 { return data }
        data.append(UInt8(byte))
    }
    // Discard the rest of an oversized message before reading another one.
    while true { let byte = fgetc(stdin); if byte == EOF || byte == 10 { break } }
    return Data()
}

var initialized = false
while let line = inputLine() {
    guard !line.isEmpty, let request = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
        respond(error(NSNull(), -32700, "JSON inválido.")); continue
    }
    guard request["jsonrpc"] as? String == "2.0", let method = request["method"] as? String else {
        respond(error(request["id"] ?? NSNull(), -32600, "Pedido JSON-RPC inválido.")); continue
    }
    if method == "notifications/initialized" { continue }
    guard let id = request["id"] else { continue }
    switch method {
    case "initialize":
        initialized = true
        respond(["jsonrpc": "2.0", "id": id, "result": [
            "protocolVersion": "2025-11-25", "capabilities": ["tools": [:] as [String: Any]],
            "serverInfo": ["name": "dante-live", "title": "Dante Live", "version": "1.1.0"],
            "instructions": "Confira studio_overview e o perfil ativo antes de editar. Consulte scene_items, source_options e display_list. A live, sua preparação e a contagem regressiva bloqueiam edições."
        ]])
    case "ping":
        respond(["jsonrpc": "2.0", "id": id, "result": [:] as [String: Any]])
    case "tools/list" where initialized:
        respond(["jsonrpc": "2.0", "id": id, "result": ["tools": tools]])
    case "tools/call" where initialized:
        let params = request["params"] as? [String: Any] ?? [:]
        guard let name = params["name"] as? String, tools.contains(where: { $0["name"] as? String == name }),
              let arguments = params["arguments"] as? [String: Any] else {
            respond(error(id, -32602, "Ferramenta ou argumentos inválidos.")); continue
        }
        do {
            try AgentCatalog.validate(name, arguments)
            let result = try appCall(name, arguments)
            let content = String(data: json(result) ?? Data("{}".utf8), encoding: .utf8) ?? "{}"
            respond(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": content]], "structuredContent": result, "isError": false]])
        } catch {
            respond(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": error.localizedDescription]], "isError": true]])
        }
    default:
        respond(error(id, -32601, "Método MCP não disponível."))
    }
}
