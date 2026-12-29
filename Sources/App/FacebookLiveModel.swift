import AppKit
import Combine
import UniformTypeIdentifiers
import ImageIO

/// Only public IDs, a Keychain reference and the reconciliation state go to disk.
/// No OAuth responses, server URLs, cover URLs, tokens or stream keys.
struct FacebookProfile: Codable, Equatable {
    var appID = ""
    var page: FacebookPage?
    var remembered = false
    var event: FacebookEvent?
    var uncertain = false
    var keyAccount: String { "meta-page-" + (page?.id ?? "") }
    func validate() throws {
        guard appID.isEmpty || FacebookAPI.validID(appID),
              page.map({ FacebookAPI.validID($0.id) && !$0.name.isEmpty }) ?? (!remembered && event == nil && !uncertain),
              event.map({ FacebookAPI.validID($0.id) && !uncertain }) ?? true else {
            throw FacebookIssue.invalid("Arquivo da conexão com a Meta inválido.")
        }
    }
}

@MainActor
final class FacebookLiveModel: ObservableObject {
    @Published private(set) var profile = FacebookProfile()
    @Published private(set) var pages: [FacebookPage] = []
    @Published private(set) var events: [FacebookEvent] = []
    @Published private(set) var busy = false
    @Published private(set) var connected = false
    @Published var title = ""
    @Published var details = ""
    @Published var start = Date().addingTimeInterval(3600)
    @Published var scheduling = false
    @Published var coverURL = ""
    @Published private(set) var image: Data?
    @Published var message: String?
    @Published var failure: String?
    @Published var login: FacebookLogin?
    private let file: URL
    private let vault: LiveKeyVault
    private let api: FacebookAPI
    private var pageTokens: [String: String] = [:]
    private var sessionID = UUID()
    private var readOnly = false
    private var worker: Task<Void, Never>?
    var working: Bool { busy || login != nil }
    var lockedEvent: Bool { profile.event != nil || profile.uncertain }

    init(directory: URL, vault: LiveKeyVault, api: FacebookAPI = FacebookAPI()) {
        file = directory.appendingPathComponent("facebook-api.json")
        self.vault = vault
        self.api = api
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let stored = try JSONDecoder().decode(FacebookProfile.self, from: Data(contentsOf: file))
            try stored.validate()
            profile = stored
        } catch {
            readOnly = true
            failure = "A configuração da Meta está danificada e foi preservada. Use RTMPS manual até recuperá-la."
        }
    }

    private func save(_ change: (inout FacebookProfile) -> Void) throws {
        guard !readOnly else { throw FacebookIssue.invalid("Não foi possível atualizar a configuração da Meta.") }
        var next = profile
        change(&next)
        try next.validate()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
        profile = next
    }

    func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !working, !readOnly else { return }
        busy = true
        message = nil
        failure = nil
        worker = Task { [weak self] in
            guard let self else { return }
            defer { self.busy = false; self.worker = nil }
            do { try await action() }
            catch { self.failure = error.localizedDescription }
        }
    }

    func beginLogin(appID: String) {
        guard !working, !readOnly else { return }
        do {
            let flow = try FacebookLogin(appID: appID.trimmingCharacters(in: .whitespacesAndNewlines))
            try save { $0.appID = flow.appID }
            failure = nil
            login = flow
        } catch { failure = error.localizedDescription }
    }

    func finishLogin(_ flow: FacebookLogin, result: Result<String,Error>) {
        guard login?.id == flow.id else { return }
        login = nil
        perform {
            let choices = try await self.api.pages(userToken: result.get())
            try self.setPages(choices)
        }
    }

    func connect(pageToken: String) async throws {
        let token = pageToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let page = try await api.page(token: token)
        try setPages([(page,token)])
    }

    private func setPages(_ choices: [(FacebookPage,String)]) throws {
        guard !choices.isEmpty else { throw FacebookIssue.invalid("Nenhuma Página disponível. Confira o acesso e as permissões do aplicativo Meta.") }
        if let page = profile.page, lockedEvent || profile.remembered, !choices.contains(where: { $0.0.id == page.id }) {
            throw FacebookIssue.invalid("Reconecte a Página \(page.name) ou desconecte a conta salva antes de mudar de Página.")
        }
        let previous = choices.first { $0.0.id == profile.page?.id }
        let chosen = previous ?? (choices.count == 1 ? choices.first : nil)
        if profile.remembered, let chosen { try vault.save(chosen.1,profile.keyAccount) }
        try save { $0.page = chosen?.0 }
        sessionID = UUID()
        pageTokens = Dictionary(uniqueKeysWithValues: choices.map { ($0.0.id,$0.1) })
        pages = choices.map { $0.0 }
        events = []
        connected = chosen != nil
        message = connected ? "Página conectada." : "Escolha a Página que vai transmitir."
    }

    func select(_ id: String) throws {
        guard !lockedEvent, let page = pages.first(where: { $0.id == id }), pageTokens[id] != nil else {
            throw FacebookIssue.invalid("Selecione uma Página disponível.")
        }
        guard page.id != profile.page?.id else { return }
        if profile.remembered { try remember(false) }
        try save { $0.page = page }
        connected = true
        sessionID = UUID()
        events = []
        clearDraft()
    }

    func remember(_ enabled: Bool) throws {
        guard let page = profile.page else { return }
        if enabled {
            guard let token = pageTokens[page.id] else { throw FacebookIssue.invalid("Reconecte sua Página.") }
            try vault.save(token,profile.keyAccount)
            do { try save { $0.remembered = true } }
            catch { try? vault.delete(profile.keyAccount); throw error }
        } else {
            try vault.delete(profile.keyAccount)
            try save { $0.remembered = false }
        }
    }

    func restore() async throws {
        guard profile.remembered, let page = profile.page else { return }
        let token = try vault.read(profile.keyAccount)
        guard !token.isEmpty, try await api.page(token: token).id == page.id else {
            throw FacebookIssue.invalid("Reconecte a Página para renovar o acesso.")
        }
        try setPages([(page,token)])
    }

    func disconnect() throws {
        if profile.remembered { try remember(false) }
        pageTokens.removeAll()
        connected = false
        pages = []
        events = []
        sessionID = UUID()
        clearDraft()
        if !lockedEvent { try save { $0.page = nil } }
        message = "Acesso removido deste Mac. Os eventos no Facebook foram preservados."
    }

    private func clearDraft() {
        title = ""; details = ""; image = nil; coverURL = ""; scheduling = false
        start = Date().addingTimeInterval(3600)
    }

    func chooseCover() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg,.png]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 1920] as CFDictionary
        guard let src = CGImageSourceCreateWithURL(url as CFURL,nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(src,0,options),
              let jpeg = NSBitmapImageRep(cgImage: thumb).representation(using: .jpeg, properties: [.compressionFactor: 0.87]),
              jpeg.count <= 4_000_000 else {
            failure = "Não foi possível preparar a capa. Use uma foto JPEG ou PNG."; return
        }
        image = jpeg
        failure = nil
    }
    func removeCover() { image = nil }

    private func credentials() throws -> (FacebookPage, String) {
        guard connected, let page = profile.page, let token = pageTokens[page.id] else {
            throw FacebookIssue.invalid("Conecte a Página na aba Facebook Live. Você também pode escolher RTMPS manual.")
        }
        return (page,token)
    }

    private func plan() throws -> FacebookPlan {
        let (page,_) = try credentials()
        guard !profile.uncertain else { throw FacebookIssue.invalid("Confira os eventos da Página antes de criar outra transmissão.") }
        let name = (profile.event?.title ?? title).trimmingCharacters(in: .whitespacesAndNewlines)
        guard profile.event != nil || (!name.isEmpty && name.count <= 254 && details.utf8.count <= 5000) else {
            throw FacebookIssue.invalid("No Facebook, use título de 1 a 254 caracteres e descrição de até 5.000 bytes.")
        }
        return FacebookPlan(session: sessionID, page: page, title: name.isEmpty ? "Evento sem título" : name,
                            description: profile.event == nil ? details : "", event: profile.event)
    }

    func confirmation(mode: FacebookMode) throws -> FacebookConnection {
        guard !working, !scheduling else { throw FacebookIssue.invalid("Conclua o agendamento ou selecione Transmitir agora na aba Facebook Live.") }
        return FacebookConnection(server: "", key: "", mode: mode, plan: try plan())
    }

    func scheduleReview() throws -> FacebookSchedule {
        guard scheduling, !lockedEvent, start > Date(), coverURL.isEmpty || FacebookAPI.validCoverURL(coverURL) else {
            throw FacebookIssue.invalid("Confira a data futura e, se informada, a URL HTTPS da imagem de capa.")
        }
        return FacebookSchedule(plan: try plan(), start: start, image: image, coverURL: coverURL)
    }
    func schedule(_ review: FacebookSchedule) async throws {
        let current = try scheduleReview()
        guard current.plan == review.plan, current.start == review.start, current.image == review.image, current.coverURL == review.coverURL else {
            throw FacebookIssue.invalid("O evento mudou. Revise novamente antes de agendar.")
        }
        let result = try await create(review.plan, schedule: review)
        message = "Evento \(result.0.id) criado no Facebook. Confira a capa e o horário no Live Producer."
    }

    // Persist a marker *before* the non-idempotent POST. A dropped response or crash
    // must never silently issue another POST for the same broadcast.
    private func create(_ plan: FacebookPlan, schedule: FacebookSchedule? = nil) async throws -> (FacebookEvent,String) {
        let (_,token) = try credentials()
        try save { $0.uncertain = true }
        do {
            let result = try await api.create(plan: plan, token: token, schedule: schedule)
            try save { $0.uncertain = false; $0.event = result.0 }
            scheduling = false
            return result
        } catch FacebookIssue.refused(let code) {
            try save { $0.uncertain = false }
            throw FacebookIssue.refused(code)
        }
    }

    func refresh() async throws {
        let (page,token) = try credentials()
        events = try await api.events(page: page.id, token: token)
        message = events.isEmpty ? "Nenhum evento disponível entre as lives recentes. Confira o Live Producer." : "Escolha a live que deseja usar."
    }
    func selectEvent(_ id: String) throws {
        guard let event = events.first(where: { $0.id == id }) else { return }
        try save { $0.event = event; $0.uncertain = false }
        clearDraft()
    }
    func releaseEvent() throws {
        try save { $0.event = nil; $0.uncertain = false }
        clearDraft()
        events = []
        message = "Seleção local removida. Nenhum evento foi cancelado no Facebook."
    }

    func prepare(_ connection: FacebookConnection) async throws -> FacebookConnection {
        guard let expected = connection.plan, expected == (try plan()), !scheduling, !working else {
            throw FacebookIssue.invalid("A seleção da Página mudou. Confirme a transmissão novamente.")
        }
        let (page,token) = try credentials()
        let address: String
        if let event = expected.event {
            address = try await api.ingest(event: event, page: page.id, token: token)
        } else {
            let result = try await create(expected)
            address = result.1
        }
        try Task.checkCancellation()
        guard sessionID == expected.session, profile.page == page else { throw FacebookIssue.invalid("A conta mudou. Confirme os destinos novamente.") }
        return try FacebookAPI.connection(address, mode: connection.mode)
    }
}
