import SwiftUI

struct FacebookAccountView: View {
    @ObservedObject var account: FacebookLiveModel
    @ObservedObject var model: StudioModel
    @LegacyState private var appID = ""
    @LegacyState private var pageToken = ""
    @LegacyState private var review: FacebookSchedule?
    @LegacyState private var releaseSelection = false
    @LegacyState private var advanced = false
    private var locked: Bool { model.updateCheckBlocked || model.updateInstalling || account.working }
    private var pageName: String { account.profile.page?.name ?? "Escolha uma Página" }
    private var when: String { account.start.formatted(date: .abbreviated, time: .shortened) }

    var body: some View {
        Group {
            Section {
                if account.pages.isEmpty { connect }
                else { selection }
                if account.busy { ProgressView("Consultando a Meta…").controlSize(.small) }
                if let error = account.failure { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                if let message = account.message { Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            } header: { Text("Conta e Página") }
            if account.connected {
                Section("Transmissão no Facebook") {
                    if account.profile.uncertain {
                        Label("Criação sem resposta. Consulte a lista ou confira o Live Producer antes de repetir.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else if let event = account.profile.event {
                        Label(event.title.isEmpty ? "Evento selecionado" : event.title, systemImage: "calendar.badge.checkmark").font(.headline)
                        Text(eventLabel(event)).font(.callout)
                        Text("Ao transmitir, o Dante reutilizará esse evento. Confira o horário e a publicação no Live Producer.")
                    } else { draft }
                    if account.lockedEvent {
                        Button("Preparar outra live…") { releaseSelection = true }
                    }
                    Button("Consultar eventos da Página") { account.perform { try await account.refresh() } }
                    ForEach(account.events) { event in
                        Button {
                            account.perform { try account.selectEvent(event.id) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(event.title.isEmpty ? "Evento sem título" : event.title).lineLimit(2)
                                Text(eventLabel(event)).font(.caption).foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.borderless)
                    }
                }
                .alert("Remover a seleção local?", isPresented: $releaseSelection) {
                    Button("Voltar", role: .cancel) {}
                    Button("Preparar outra") { if !locked { account.perform { try account.releaseEvent() } } }
                } message: {
                    Text("Confira antes se já existe um evento no Facebook. Esta ação não cancela a publicação na Página.")
                }
                .alert("Agendar no Facebook?", isPresented: Binding(get: { review != nil }, set: { if !$0 { review = nil } }), presenting: review) { item in
                    Button("Cancelar", role: .cancel) {}
                    Button("Agendar na Página") { if !locked { account.perform { try await account.schedule(item) } } }
                } message: { item in
                    Text("Página: \(item.plan.page.name)\n\(item.plan.title)\n\(when) • \(TimeZone.current.identifier)\nO anúncio poderá ficar público. O YouTube é agendado separadamente. O Dante só envia o vídeo quando você confirmar a transmissão.")
                }
            }
        }
        .disabled(locked && account.login == nil)
        .onAppear { appID = account.profile.appID }
        .sheet(item: $account.login) { flow in
            VStack(alignment: .leading) {
                HStack {
                    Text("Entrar em www.facebook.com").font(.headline)
                    Spacer()
                    Button("Cancelar") { account.login = nil }.keyboardShortcut(.cancelAction)
                }
                FacebookLoginView(flow: flow) { account.finishLogin(flow, result: $0) }
            }.padding().frame(minWidth: 520, idealWidth: 620, minHeight: 440, idealHeight: 620)
        }
    }

    private func eventLabel(_ event: FacebookEvent) -> String {
        let time = event.start?.formatted(date: .abbreviated, time: .shortened) ?? "Horário no Live Producer"
        return "\(time) • ID \(event.id)"
    }

    @ViewBuilder private var connect: some View {
        if let page = account.profile.page {
            Text("Página anterior: \(page.name)").font(.headline)
            if account.profile.remembered {
                Button("Retomar acesso salvo") { account.perform { try await account.restore() } }
            }
            if account.lockedEvent {
                Text("Há uma preparação pendente nessa Página. Reconecte ou remova a seleção para mudar de Página.")
                Button("Remover seleção local…") { releaseSelection = true }
                    .alert("Remover a seleção deste Mac?", isPresented: $releaseSelection) {
                        Button("Cancelar", role: .cancel) {}
                        Button("Remover") { if !locked { account.perform { try account.releaseEvent() } } }
                    } message: { Text("O evento será preservado no Facebook. Confira o Live Producer para evitar duplicatas.") }
            }
            Button("Esquecer acesso neste Mac") { account.perform { try account.disconnect() } }
        }
        TextField("ID do aplicativo Meta", text: $appID, prompt: Text("ID numérico, sem segredo"))
        Button("Conectar com o Facebook") { account.beginLogin(appID: appID) }
            .studioAction(prominent: true).disabled(!FacebookAPI.validID(appID))
        Text("Use um aplicativo Meta com login para desktop e acesso a Páginas. Para transmitir sem configurar um app, escolha RTMPS manual.")
            .font(.callout).foregroundStyle(.secondary)
        Link("Como configurar o acesso à Página", destination: URL(string:"https://github.com/dantetesta/dante-live/blob/main/docs/FACEBOOK.md")!)
        Link("Abrir aplicativos da Meta", destination: URL(string:"https://developers.facebook.com/apps/")!)
        DisclosureGroup("Avançado • usar token da Página", isExpanded: $advanced) {
            SecureField("Token de acesso da Página", text: $pageToken)
            Button("Validar e conectar Página") {
                let token = pageToken
                pageToken = ""
                account.perform { try await account.connect(pageToken: token) }
            }.disabled(pageToken.isEmpty)
            Text("Use apenas um token de Página gerado por você. Nunca cole a senha ou o segredo do aplicativo.").font(.caption)
        }
    }

    @ViewBuilder private var selection: some View {
        Picker("Página", selection: Binding(get: { account.profile.page?.id ?? "" }, set: { id in
            account.perform { try account.select(id) }
        })) {
            if !account.connected { Text("Escolha uma Página").tag("") }
            ForEach(account.pages) { page in Text("\(page.name) • \(page.id)").tag(page.id) }
        }.studioPicker().disabled(account.lockedEvent)
        if account.connected {
            Toggle("Guardar acesso à Página no Acesso às Chaves", isOn: Binding(get: { account.profile.remembered }, set: { enabled in
                account.perform { try account.remember(enabled) }
            }))
        }
        Button("Desconectar deste Mac") { account.perform { try account.disconnect() } }
    }

    @ViewBuilder private var draft: some View {
        Picker("Quando", selection: $account.scheduling) {
            Text("Transmitir agora").tag(false)
            Text("Agendar evento").tag(true)
        }.studioPicker()
        TextField("Título", text: $account.title, prompt: Text("Título no Facebook"))
        TextField("Descrição", text: $account.details, axis: .vertical).lineLimit(2...6)
        if account.scheduling {
            DatePicker("Data e hora", selection: $account.start, displayedComponents: [.date,.hourAndMinute])
            Text(TimeZone.current.identifier).font(.caption).foregroundStyle(.secondary)
            HStack {
                if let data = account.image, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().scaledToFit().frame(width: 112, height: 64)
                    Button("Remover") { account.removeCover() }
                }
                Button("Escolher capa do anúncio…") { account.chooseCover() }
            }
            TextField("Capa do evento", text: $account.coverURL, prompt: Text("https://… (opcional)"))
            Text("O arquivo vai para o anúncio e a sala de espera. Para a capa do evento, a Meta pede um link público de imagem HTTPS.").font(.caption)
            Button("Revisar agendamento…") {
                do { review = try account.scheduleReview() }
                catch { account.failure = error.localizedDescription }
            }.studioAction(prominent: true)
        } else {
            Text("A live será criada em \(pageName) quando você confirmar e a contagem terminar. Para incluir capa de divulgação, escolha Agendar evento.").font(.callout)
        }
    }
}
