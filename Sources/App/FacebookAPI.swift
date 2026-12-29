import Foundation

struct FacebookPage: Identifiable, Codable, Equatable {
    let id: String
    let name: String
}

struct FacebookEvent: Identifiable, Codable, Equatable {
    let id: String
    let title: String
    let start: Date?
}

struct FacebookPlan: Equatable {
    let session: UUID
    let page: FacebookPage
    let title: String
    let description: String
    let event: FacebookEvent?
}

struct FacebookSchedule: Identifiable {
    let id = UUID()
    let plan: FacebookPlan
    let start: Date
    let image: Data?
    let coverURL: String
}

enum FacebookIssue: LocalizedError {
    case refused(Int), uncertain, invalid(String)
    var errorDescription: String? {
        switch self {
        case .refused(190), .refused(102): return "A autorização expirou. Reconecte a Página do Facebook."
        case .refused(10), .refused(200): return "A Meta não autorizou a operação. Confira o acesso à Página, as permissões do app e a elegibilidade para lives."
        case .refused(1000): return "O Facebook recusou a data do evento. Escolha outro horário."
        case .refused(1005): return "O Facebook não conseguiu usar a capa. Confira a imagem ou o endereço público."
        case .refused(let code): return "A Meta recusou a solicitação (código \(code)). Confira os dados e as permissões da Página."
        case .uncertain: return "Não foi possível confirmar a resposta da Meta. Confira a conexão e consulte os eventos antes de repetir."
        case .invalid(let reason): return reason
        }
    }
}

// Never forward the Authorization header or a multipart body to a redirect.
private final class FacebookTransport: NSObject, URLSessionTaskDelegate {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 45
        return URLSession(configuration: configuration, delegate: FacebookTransport(), delegateQueue: nil)
    }()
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct FacebookAPI {
    static let version = "v27.0"
    typealias Send = (URLRequest) async throws -> (Data, Int)
    private let send: Send
    init(send: Send? = nil) {
        self.send = send ?? { request in
            let (data, response) = try await FacebookTransport.session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }
    static func validID(_ id: String) -> Bool {
        (1...32).contains(id.utf8.count) && id.utf8.allSatisfy { (48...57).contains($0) }
    }
    static func validToken(_ value: String) -> Bool {
        (1...8192).contains(value.utf8.count) && value.utf8.allSatisfy { (33...126).contains($0) }
    }
    static func validCoverURL(_ value: String) -> Bool {
        guard value.utf8.count <= 2048, let u = URLComponents(string: value),
              u.scheme == "https", let host = u.host, host.contains("."), !host.hasSuffix(".local"),
              u.user == nil, u.password == nil, u.fragment == nil, u.url != nil else { return false }
        return true
    }

    private func request(_ path: String, token: String, query: [String: String] = [:],
                         post: [String: String]? = nil, image: Data? = nil) async throws -> [String: Any] {
        guard Self.validToken(token) else { throw FacebookIssue.invalid("Reconecte sua Página no Facebook.") }
        var parts = URLComponents(string: "https://graph.facebook.com/\(Self.version)/\(path)")!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = parts.url else { throw FacebookIssue.invalid("Parâmetros de consulta inválidos.") }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let post {
            let boundary = "Dante-\(UUID().uuidString)"
            var data = Data()
            func line(_ s: String) { data.append(contentsOf: (s + "\r\n").utf8) }
            for (name, value) in post {
                line("--\(boundary)")
                line("Content-Disposition: form-data; name=\"\(name)\"")
                line("")
                line(value)
            }
            if let image {
                line("--\(boundary)")
                line("Content-Disposition: form-data; name=\"schedule_custom_profile_image\"; filename=\"capa.jpg\"")
                line("Content-Type: image/jpeg")
                line("")
                data.append(image)
                line("")
            }
            line("--\(boundary)--")
            request.httpMethod = "POST"
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            request.httpBody = data
        }
        try Task.checkCancellation()
        let response: (Data, Int)
        do { response = try await send(request) } catch { throw FacebookIssue.uncertain }
        let (data, status) = response
        guard ((200...299).contains(status) || (400...499).contains(status)), data.count <= 4_000_000,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw FacebookIssue.uncertain }
        if let error = json["error"] as? [String: Any] {
            // Error messages can include the request URL, token or stream key.
            guard (error["is_transient"] as? Bool) != true else { throw FacebookIssue.uncertain }
            throw FacebookIssue.refused(error["code"] as? Int ?? status)
        }
        guard (200...299).contains(status) else { throw FacebookIssue.uncertain }
        return json
    }

    // Only opaque cursors are reused. Never follow a paging.next URL containing a token.
    private func list(_ path: String, fields: String, token: String, pages: Int) async throws -> [[String: Any]] {
        var query = ["fields": fields, "limit": "100"]
        var result = [[String: Any]]()
        for _ in 0..<pages {
            let json = try await request(path, token: token, query: query)
            guard let items = json["data"] as? [[String: Any]] else { throw FacebookIssue.uncertain }
            result += items
            let paging = json.object("paging")
            let after = paging.object("cursors").string("after")
            guard !paging.string("next").isEmpty, !after.isEmpty, after != query["after"] else { break }
            query["after"] = after
        }
        return result
    }

    func pages(userToken: String) async throws -> [(FacebookPage, String)] {
        var ids = Set<String>()
        return try await list("me/accounts", fields: "id,name,access_token", token: userToken, pages: 10).compactMap { item in
            let page = FacebookPage(id: item.string("id"), name: item.string("name"))
            let token = item.string("access_token")
            guard Self.validID(page.id), !page.name.isEmpty, Self.validToken(token), ids.insert(page.id).inserted else { return nil }
            return (page,token)
        }
    }

    func page(token: String) async throws -> FacebookPage {
        let me = try await request("me", token: token, query: ["fields":"id,name,category"])
        guard Self.validID(me.string("id")), !me.string("name").isEmpty, !me.string("category").isEmpty else {
            throw FacebookIssue.invalid("Use um token de Página, não um token pessoal.")
        }
        return FacebookPage(id: me.string("id"), name: me.string("name"))
    }

    private static let selectable = ["SCHEDULED_LIVE", "SCHEDULED_UNPUBLISHED", "SCHEDULED", "UNPUBLISHED", "PREVIEW"]
    func events(page: String, token: String) async throws -> [FacebookEvent] {
        guard Self.validID(page) else { throw FacebookIssue.invalid("Página inválida.") }
        let items = try await list("\(page)/live_videos", fields: "id,title,status,planned_start_time", token: token, pages: 3)
        var ids = Set<String>()
        return items.compactMap { row in
            let id = row.string("id")
            guard Self.validID(id), Self.selectable.contains(row.string("status")), ids.insert(id).inserted else { return nil }
            let time = (row["planned_start_time"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                ?? ISO8601DateFormatter().date(from: row.string("planned_start_time"))
            return FacebookEvent(id: id, title: row.string("title"), start: time)
        }
    }

    func create(plan: FacebookPlan, token: String, schedule: FacebookSchedule? = nil) async throws -> (FacebookEvent, String) {
        guard Self.validID(plan.page.id), plan.event == nil else { throw FacebookIssue.invalid("Confira a Página e o evento.") }
        var fields = ["title": plan.title, "description": plan.description, "status": "LIVE_NOW", "stop_on_delete_stream": "true"]
        if let schedule {
            var params: [String: Any] = ["start_time": Int(schedule.start.timeIntervalSince1970)]
            if !schedule.coverURL.isEmpty { params["cover"] = schedule.coverURL }
            fields["event_params"] = jsonString(params)
            fields["status"] = "SCHEDULED_LIVE"
        }
        let json = try await request("\(plan.page.id)/live_videos", token: token, post: fields, image: schedule?.image)
        let id = json.string("id")
        guard Self.validID(id) else { throw FacebookIssue.uncertain }
        return (FacebookEvent(id: id, title: plan.title, start: schedule?.start), json.string("secure_stream_url"))
    }

    func ingest(event: FacebookEvent, page: String, token: String) async throws -> String {
        guard Self.validID(event.id), Self.validID(page) else { throw FacebookIssue.invalid("Evento inválido.") }
        let json = try await request(event.id, token: token, query: ["fields":"id,title,status,from,secure_stream_url"])
        guard json.string("id") == event.id, json.object("from").string("id") == page,
              Self.selectable.contains(json.string("status")), json.string("title") == event.title else {
            throw FacebookIssue.invalid("Essa live mudou ou não está disponível. Atualize a lista e confirme o evento na Página correta.")
        }
        return json.string("secure_stream_url")
    }

    static func connection(_ address: String, mode: FacebookMode) throws -> FacebookConnection {
        let invalid = FacebookIssue.invalid("A Meta não retornou um destino RTMPS válido. Confira a transmissão no Live Producer.")
        guard let u = URLComponents(string: address), u.scheme == "rtmps", u.user == nil, u.password == nil,
              u.fragment == nil, let host = u.host?.lowercased(), u.port == nil || u.port == 443,
              u.percentEncodedPath.hasPrefix("/rtmp/") else { throw invalid }
        let server = "rtmps://\(host):443/rtmp/"
        var key = String(u.percentEncodedPath.dropFirst(6))
        guard !key.isEmpty, !key.contains("/"), let decoded = key.removingPercentEncoding,
              !decoded.contains("/"), decoded.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { throw invalid }
        if let query = u.percentEncodedQuery { key += "?" + query }
        guard key.utf8.count <= 4096, !key.contains("://") else { throw invalid }
        guard (try? FacebookSettings(server: server).validate()) != nil else { throw invalid }
        return FacebookConnection(server: server, key: key, mode: mode)
    }
}
