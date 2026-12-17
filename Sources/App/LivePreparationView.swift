import SwiftUI
import AppKit

/// Broadcast metadata is separate from account credentials and encoder presets.
struct LivePreparationView: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var youtube: YouTubeModel
    @ObservedObject var settings: LiveSettingsModel
    @LegacyState private var showingLibrary = false
    @LegacyState private var transmitAfterLibrary = false
    @LegacyState private var showingSchedule = false
    @LegacyState private var editorPage = "content"
    @FocusState private var titleFocused: Bool
    private var locked: Bool { model.active || model.preparingLive || model.pendingLive != nil || model.updateInstalling || model.countdown.remaining != nil || youtube.busy }
    private var missingTitle: Bool { youtube.state.draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var titleTooLong: Bool { youtube.state.draft.title.count > 100 }
    private var usingYouTubeAPI: Bool { settings.document.youtubeMode == true }
    private func manual<T>(_ path: WritableKeyPath<ManualLiveDraft, T>) -> Binding<T> {
        Binding(get: { settings.manualDraft[keyPath: path] }, set: { settings.editManualDraft(path, $0) })
    }
    private func draft<T>(_ path: WritableKeyPath<YouTubeDraft, T>) -> Binding<T> {
        Binding(get: { youtube.state.draft[keyPath: path] }, set: { value in youtube.editDraft { $0[keyPath: path] = value } })
    }
    private var hasExistingLive: Bool {
        youtube.state.createdBroadcast != nil || youtube.state.selectedBroadcast != nil || youtube.state.creationUncertain
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Picker("Destino da transmissão", selection: Binding(get: { usingYouTubeAPI ? "api" : "rtmp" }, set: { mode in settings.edit({ $0.youtubeMode = mode == "api" }, immediate: true) })) {
                    Text("YouTube").tag("api")
                    Text("RTMP / RTMPS").tag("rtmp")
                }.pickerStyle(.segmented).labelsHidden().frame(width: 222)
                if usingYouTubeAPI, youtube.account != nil {
                    Divider().frame(height: 24)
                    channel
                    Spacer(minLength: 0)
                    libraryActions
                } else { Spacer() }
            }.disabled(locked)
            if !usingYouTubeAPI {
                manualPreparation
            } else if youtube.account == nil {
                ContentUnavailableView {
                    Label("Conecte seu canal", systemImage: "person.crop.rectangle.badge.plus")
                } description: {
                    Text("Na guia Conta YouTube, importe a configuração Google e conecte o canal onde você vai transmitir.")
                } actions: {
                    Button("Conectar YouTube") { model.outputTab = "youtube" }.buttonStyle(.borderedProminent)
                }
            } else {
                GeometryReader { geometry in
                    ScrollView {
                        if hasExistingLive {
                            existingLive
                        } else {
                            // Explicit columns keep the cover from consuming half of the form.
                            // At compact widths all fields remain reachable in one scroll area.
                            if geometry.size.width >= 722 {
                                HStack(alignment: .top, spacing: 20) {
                                    editor.disabled(locked).frame(maxWidth: .infinity)
                                    preview.disabled(locked).frame(width: 264)
                                }
                            } else {
                                VStack(spacing: 20) { editor; preview }.disabled(locked)
                            }
                        }
                    }.scrollIndicators(.visible)
                }
                if let message = youtube.message {
                    Text(message).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if youtube.busy { HStack { ProgressView().controlSize(.small); Text("Preparando no YouTube…").font(.callout) } }
                if youtube.canEditDraft { actions }
            }
        }
        .font(.system(size: 14))
        .onDisappear { youtube.flush(); settings.flush() }
        .studioPanel(isPresented: $showingLibrary, title: "Minhas lives", onDismiss: {
            if transmitAfterLibrary { transmitAfterLibrary = false; model.transmitSelectedFromSettings() }
        }) {
            YouTubeLibraryView(youtube: youtube, forTransmission: false, onTransmit: {
                transmitAfterLibrary = true; showingLibrary = false
            }) { showingLibrary = false }
        }
        .studioPanel(isPresented: $showingSchedule, title: "Agendar live") {
            LiveScheduleView(youtube: youtube) {
                settings.edit({ $0.youtubeMode = true }, immediate: true)
                showingSchedule = false
                youtube.schedule()
            }
        }
    }
    private var manualPreparation: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Label(settings.selectedChannel?.name ?? "Conexão RTMP manual", systemImage: "antenna.radiowaves.left.and.right").font(.headline)
                Spacer()
                Button("Configurar conexão") { model.outputTab = "connection" }
            }
            if settings.document.server.isEmpty {
                Label("Informe o servidor e a chave na guia Conexão antes de transmitir.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else {
                Text(settings.document.server).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            GeometryReader { geometry in
                ScrollView {
                    Group {
                        if geometry.size.width >= 722 {
                            HStack(alignment: .top, spacing: 20) {
                                manualDetails.frame(maxWidth: .infinity)
                                manualCover.frame(width: 280)
                            }
                        } else {
                            VStack(spacing: 20) { manualDetails; manualCover }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.scrollIndicators(.visible).disabled(locked)
            }
            if let problem = settings.problem { Text(problem).font(.callout).foregroundStyle(.red) }
            HStack {
                Label(settings.status, systemImage: "internaldrive").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Salvar preparação") {
                    if settings.saveManualDraft() { settings.edit({ $0.youtubeMode = false }, immediate: true); model.showingOutput = false }
                }.buttonStyle(.borderedProminent)
                    .disabled(locked || settings.manualDraft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || settings.manualDraft.title.count > 100 || settings.manualDraft.description.utf8.count > 5_000)
            }
        }
    }
    private var manualDetails: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionHeading("Preparação local", subtitle: "Guarde os dados da live neste Mac.", icon: "text.alignleft")
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Título").fontWeight(.semibold)
                    Spacer()
                    Text("\(settings.manualDraft.title.count)/100").font(.caption.monospacedDigit()).foregroundStyle(settings.manualDraft.title.count > 100 ? .red : .secondary)
                }
                TextField("Título da transmissão", text: manual(\.title))
                    .textFieldStyle(.plain).font(.system(size: 16)).padding(12).frame(minHeight: 48)
                    .background(fieldBackground).overlay(fieldBorder)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack { Text("Descrição").fontWeight(.semibold); Spacer(); Text("\(settings.manualDraft.description.utf8.count)/5000 bytes").font(.caption.monospacedDigit()).foregroundStyle(settings.manualDraft.description.utf8.count > 5_000 ? .red : .secondary) }
                TextEditor(text: manual(\.description)).scrollContentBackground(.hidden).padding(8).frame(height: 150)
                    .background(fieldBackground).overlay(fieldBorder)
            }
            Label("RTMP transmite áudio e vídeo. Sem conectar a API, o Dante não altera título, descrição, capa ou agendamento no YouTube.", systemImage: "info.circle")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Link("Configurar estes dados no YouTube Studio", destination: URL(string: "https://studio.youtube.com")!)
                .font(.callout)
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(cardBackground)
    }
    private var manualCover: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeading("Capa de referência", subtitle: "Visualize a capa escolhida para esta preparação.", icon: "photo")
            Button { settings.chooseManualCover() } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.07))
                    if let url = settings.manualCoverURL, let image = NSImage(contentsOf: url) {
                        Image(nsImage: image).resizable().scaledToFit()
                    } else {
                        Label("Escolher capa", systemImage: "photo.badge.plus").foregroundStyle(.secondary)
                    }
                }.aspectRatio(16/9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain)
            if settings.manualDraft.thumbnailFile != nil {
                Button("Remover capa", role: .destructive) { settings.editManualDraft(\.thumbnailFile, nil) }
            }
            Text("JPEG ou PNG • até 2 MB • preferencialmente 16:9.").font(.caption).foregroundStyle(.secondary)
            Divider()
            Text(settings.manualDraft.title.isEmpty ? "Sua próxima live" : settings.manualDraft.title).font(.headline).lineLimit(3)
            Text("Esta imagem fica somente no Dante Live. Envie a capa ao YouTube Studio para que apareça para o público.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(cardBackground)
    }
    private var channel: some View {
        Picker("Canal", selection: Binding(get: { youtube.preferences.selectedAccount ?? "" }, set: { youtube.selectAccount($0) })) {
            ForEach(youtube.preferences.accounts) { Text($0.name).tag($0.id) }
        }.pickerStyle(.menu).lineLimit(1).frame(maxWidth: 236).help(youtube.account?.name ?? "Canal")
    }
    private func newLive() {
        guard youtube.newDraft() else { return }
        editorPage = "content"
        titleFocused = true
    }
    private var libraryActions: some View {
        StudioGlassGroup {
            HStack(spacing: 8) {
                Button { showingLibrary = true } label: { Label("Minhas lives", systemImage: "rectangle.grid.2x2") }
                    .studioAction()
                if !hasExistingLive {
                    Button { newLive() } label: { Label("Nova live", systemImage: "plus") }
                        .studioAction().disabled(!youtube.canOrganizeLibrary)
                }
            }.fixedSize()
        }
    }
    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                editorTab("Conteúdo", id: "content", icon: "text.alignleft")
                editorTab("Público e interação", id: "audience", icon: "person.2")
            }.padding(4).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            if editorPage == "content" { details } else { publication }
        }
    }
    private func editorTab(_ title: String, id: String, icon: String) -> some View {
        let selected = editorPage == id
        return Button { editorPage = id } label: {
            Label(title, systemImage: icon).font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 12)
                .foregroundStyle(selected ? Color.accentColor : .secondary)
                .background(selected ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? [.isSelected] : [])
    }
    private var details: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionHeading("Sobre a live", subtitle: "O que seu público vai assistir?", icon: "text.alignleft")
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Título da live").fontWeight(.semibold)
                    Spacer()
                    Text("\(youtube.state.draft.title.count)/100").font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(titleTooLong ? .red : .secondary)
                }
                TextField("Dê um título à sua transmissão", text: draft(\.title), axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 16)).lineLimit(1...3)
                    .padding(12).frame(minHeight: 48, alignment: .leading)
                    .background(fieldBackground)
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(titleFocused ? Color.accentColor : .secondary.opacity(0.25), lineWidth: titleFocused ? 2 : 1))
                    .focused($titleFocused).accessibilityLabel("Título da live")
                if titleTooLong { Text("Use até 100 caracteres no título.").font(.caption).foregroundStyle(.red) }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text("Descrição").fontWeight(.semibold); Text("Opcional").font(.caption).foregroundStyle(.secondary) }
                ZStack(alignment: .topLeading) {
                    TextEditor(text: draft(\.description)).font(.system(size: 14))
                        .scrollContentBackground(.hidden).padding(8).frame(height: 138)
                        .accessibilityLabel("Descrição da live")
                    if youtube.state.draft.description.isEmpty {
                        Text("Conte o assunto, inclua links e apresente seus convidados.")
                            .foregroundStyle(.tertiary).padding(.horizontal, 13).padding(.top, 12)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }.background(fieldBackground).overlay(fieldBorder)
            }
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Categoria").fontWeight(.medium)
                        Picker("Categoria", selection: draft(\.category)) {
                            Text("Pessoas e blogs").tag("22"); Text("Educação").tag("27"); Text("Ciência e tecnologia").tag("28"); Text("Entretenimento").tag("24"); Text("Jogos").tag("20"); Text("Música").tag("10"); Text("Notícias e política").tag("25")
                        }.labelsHidden().controlSize(.large)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Palavras-chave").fontWeight(.medium)
                        TextField("Ex.: tecnologia, entrevista, criatividade", text: draft(\.tags))
                            .textFieldStyle(.plain).padding(12).background(fieldBackground).overlay(fieldBorder)
                            .accessibilityLabel("Palavras-chave")
                        Text("Separe as palavras por vírgulas.").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.top, 12)
            } label: { Text("Categoria e palavras-chave").fontWeight(.medium) }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(cardBackground)
    }
    private var publication: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionHeading("Público e interação", subtitle: "Escolha quem pode assistir e o atraso da transmissão.", icon: "person.2")
            VStack(alignment: .leading, spacing: 8) {
                Text("Quem pode assistir?").fontWeight(.semibold)
                HStack(spacing: 8) {
                    visibility("Pública", value: "public", icon: "globe")
                    visibility("Não listada", value: "unlisted", icon: "link")
                    visibility("Privada", value: "private", icon: "lock")
                }
                Text(youtube.state.draft.privacy == "public" ? "Qualquer pessoa pode encontrar e assistir." : youtube.state.draft.privacy == "private" ? "Acesso restrito pelas configurações do YouTube." : "Só quem tiver o link poderá assistir.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Toggle(isOn: draft(\.madeForKids)) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Conteúdo criado para crianças").fontWeight(.medium)
                    Text("Ative se esta live for feita para o público infantil.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }.toggleStyle(.switch).controlSize(.small)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("Atraso para o público").fontWeight(.semibold)
                Picker("Atraso para o público", selection: draft(\.latency)) {
                    Text("Ultrabaixo • interação com o chat").tag("ultraLow")
                    Text("Baixo • equilíbrio").tag("low")
                    Text("Normal • maior tolerância / 4K").tag("normal")
                }.labelsHidden().controlSize(.large)
                Text(youtube.state.draft.latency == "ultraLow" ? "Para conversar com o chat. Ainda há alguns segundos de atraso e a conexão precisa ser estável." : youtube.state.draft.latency == "low" ? "Equilibra interação e tolerância a oscilações da conexão." : "Mais tolerante a oscilações, com maior atraso. Use este modo para 4K.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("O retorno dos convidados é direto pelo Dante.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(cardBackground)
    }
    private func visibility(_ name: String, value: String, icon: String) -> some View {
        let selected = youtube.state.draft.privacy == value
        return Button { youtube.editDraft { $0.privacy = value } } label: {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 18))
                Text(name).font(.system(size: 12, weight: .semibold))
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.system(size: 12))
            }.frame(maxWidth: .infinity).padding(.vertical, 12)
                .foregroundStyle(selected ? Color.accentColor : .primary)
                .background(selected ? Color.accentColor.opacity(0.12) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.accentColor : .secondary.opacity(0.2), lineWidth: selected ? 1.5 : 1))
                .contentShape(RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).accessibilityLabel(name).accessibilityValue(selected ? "Selecionada" : "Não selecionada")
            .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
    private var preview: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeading("Capa da live", subtitle: "Veja como ela vai aparecer na sua lista.", icon: "photo")
            Button { youtube.chooseThumbnail() } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.07))
                    if let file = youtube.thumbnailURL(youtube.state.draft.thumbnailFile), let image = NSImage(contentsOf: file) {
                        Image(nsImage: image).resizable().scaledToFit()
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "photo.badge.plus").font(.system(size: 28, weight: .light))
                            Text("Adicionar capa").font(.system(size: 14, weight: .semibold))
                            Text("Clique para escolher uma imagem").font(.system(size: 11))
                        }.foregroundStyle(.secondary)
                    }
                }.aspectRatio(16/9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: youtube.state.draft.thumbnailFile == nil ? [5, 4] : [])))
            }.buttonStyle(.plain).accessibilityLabel(youtube.state.draft.thumbnailFile == nil ? "Adicionar capa da live" : "Trocar capa da live")
            if youtube.state.draft.thumbnailFile != nil {
                HStack {
                    Button("Trocar capa…") { youtube.chooseThumbnail() }
                    Spacer()
                    Button("Remover", role: .destructive) { youtube.editDraft { $0.thumbnailFile = nil } }
                }
            }
            Text("JPEG ou PNG • até 2 MB\nFormato recomendado: horizontal, 16:9.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Divider()
            Text(missingTitle ? "Sua próxima live" : youtube.state.draft.title).font(.system(size: 18, weight: .semibold)).lineLimit(3)
            Text(youtube.account?.name ?? "").font(.system(size: 13)).foregroundStyle(.secondary)
            Label(privacyName(youtube.state.draft.privacy), systemImage: "eye").font(.system(size: 12)).foregroundStyle(.secondary)
            Divider()
            Text("O rascunho fica neste Mac. Agendar cria o vídeo e o link no YouTube.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(cardBackground)
    }
    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { saveStatus; Spacer(minLength: 12); actionButtons }
                VStack(alignment: .leading, spacing: 12) { saveStatus; actionButtons }
            }
        }
    }
    private var saveStatus: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(youtube.draftSaveStatus, systemImage: "internaldrive").font(.system(size: 12)).foregroundStyle(.secondary)
            Text(missingTitle ? "Preencha o título para salvar ou agendar." : "A transmissão só começa pelo botão Transmitir no estúdio.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }.fixedSize(horizontal: false, vertical: true)
    }
    private var actionButtons: some View {
        StudioGlassGroup {
            HStack(spacing: 10) {
                Button { showingSchedule = true } label: { Label("Agendar…", systemImage: "calendar.badge.plus") }.studioAction()
                Button {
                    if youtube.saveDraftForLater() {
                        settings.edit({ $0.youtubeMode = true }, immediate: true)
                        model.showingOutput = false
                    }
                } label: { Label("Salvar rascunho", systemImage: "checkmark") }
                    .studioAction(prominent: true)
                    .help("Salva a preparação e fecha as configurações. Para iniciar a live, use Transmitir no estúdio.")
            }.controlSize(.large).disabled(locked || missingTitle || titleTooLong)
        }
    }
    private func sectionHeading(_ title: String, subtitle: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(.teal).frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 17, weight: .semibold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }
    private var fieldBackground: some View { RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor)) }
    private var fieldBorder: some View { RoundedRectangle(cornerRadius: 9).strokeBorder(.secondary.opacity(0.25)) }
    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.12)))
    }
    private var existingLive: some View {
        let event = youtube.selectedBroadcast
        let step = LivePreparationStep(state: youtube.state, event: event)
        let headline = event?.title ?? youtube.state.draft.title
        return VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label(step.title, systemImage: step.symbol).font(.callout.weight(.semibold))
                        .foregroundStyle(step.needsAttention ? Color.orange : .primary)
                    Spacer()
                    if let event, ["public", "private", "unlisted"].contains(event.privacy) {
                        Label(privacyName(event.privacy), systemImage: event.privacy == "private" ? "lock" : "eye")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                HStack(alignment: .center, spacing: 20) {
                    LiveCover(url: event?.thumbnailURL.flatMap(URL.init(string:)) ?? youtube.thumbnailURL(youtube.state.draft.thumbnailFile),
                              width: 208)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(headline.isEmpty ? "Live sem título" : headline)
                            .font(.system(size: 19, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                        if let event {
                            Label(event.scheduleLabel(), systemImage: "calendar").font(.callout).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                HStack(spacing: 12) {
                    Link(destination: URL(string: "https://studio.youtube.com")!) {
                        Label("YouTube Studio", systemImage: "arrow.up.right.square")
                    }
                    Spacer()
                    if youtube.state.selectedBroadcast != nil {
                        Text("Dados salvos").font(.caption).foregroundStyle(.secondary)
                        Button { youtube.refresh() } label: { Label("Atualizar lista", systemImage: "arrow.clockwise") }
                            .buttonStyle(.borderless).disabled(locked)
                    }
                }.font(.callout)
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(cardBackground)
            VStack(alignment: .leading, spacing: 10) {
                Text(step.prompt).font(.headline)
                Text(step.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                StudioGlassGroup {
                    HStack(spacing: 10) {
                        switch step {
                        case .review, .past:
                            Button { model.transmitSelectedFromSettings() } label: {
                                Label("Revisar antes de transmitir", systemImage: "checklist")
                            }.studioAction(prominent: true)
                        case .finish:
                            Button("Concluir agendamento") { youtube.schedule() }.studioAction(prominent: true)
                        case .verify, .missing:
                            Button("Escolher na biblioteca") { showingLibrary = true }.studioAction(prominent: true)
                        case .ended, .running, .unavailable: EmptyView()
                        }
                        Button { newLive() } label: { Label("Nova live", systemImage: "plus") }
                            .studioAction(prominent: step == .ended || step == .unavailable)
                    }.controlSize(.large).disabled(locked || !youtube.canOrganizeLibrary)
                }.padding(.top, 4)
            }.padding(.horizontal, 4)
        }.padding(.vertical, 4)
    }
}

/// Only known YouTube states may offer the existing, separately confirmed launch flow.
enum LivePreparationStep: Equatable {
    case verify, finish, missing, ended, running, unavailable, review, past
    init(state: YouTubeDraftState, event: YouTubeBroadcast?, now: Date = Date()) {
        if state.creationUncertain || state.streamCreationUncertain { self = .verify; return }
        if state.selectedBroadcast == nil, state.createdBroadcast != nil { self = .finish; return }
        guard let event, event.id == state.selectedBroadcast else { self = .missing; return }
        switch event.lifeCycle {
        case "complete": self = .ended
        case "live", "liveStarting": self = .running
        case "revoked": self = .unavailable
        case "created", "ready", "testing", "testStarting":
            self = (event.scheduledDate.map { $0 < now } ?? false) ? .past : .review
        default: self = .missing
        }
    }
    var needsAttention: Bool { [.verify, .missing, .past, .unavailable, .finish].contains(self) }
    var symbol: String { needsAttention ? "exclamationmark.circle" : (self == .ended ? "checkmark.circle" : "play.rectangle") }
    var title: String {
        switch self {
        case .verify: "Criação sem confirmação"
        case .finish: "Agendamento incompleto"
        case .missing: "Status a confirmar"
        case .ended: "Live encerrada"
        case .running: "Transmissão em andamento"
        case .unavailable: "Live indisponível"
        case .past: "O horário agendado já passou"
        case .review: "Live selecionada"
        }
    }
    var prompt: String {
        switch self {
        case .verify, .missing: "Confira o vídeo no YouTube"
        case .finish: "Continue o agendamento"
        case .ended, .unavailable: "Prepare sua próxima transmissão"
        case .running: "Acompanhe pelo YouTube Studio"
        case .past, .review: "Quer usar esta live?"
        }
    }
    var detail: String {
        switch self {
        case .verify: "A criação ficou sem resposta. Procure a live em Minhas lives antes de criar outra para evitar vídeos duplicados."
        case .missing: "Atualize a lista de próximas lives. Se o vídeo continuar ausente, confira o canal ou escolha outra live."
        case .finish: "O YouTube já criou o vídeo. Conclua os ajustes para manter o mesmo link."
        case .ended, .unavailable: "Crie uma nova live ou escolha uma que já esteja agendada em Minhas lives."
        case .running: "Confira o estado da transmissão antes de preparar outra live."
        case .review, .past: "Revise os dados atuais no YouTube antes de entrar no ar. A transmissão só começa depois da sua confirmação."
        }
    }
}

struct LiveScheduleView: View {
    @ObservedObject var youtube: YouTubeModel
    var onSchedule: () -> Void
    @StudioDismiss private var dismiss
    @LegacyState private var date = Date().addingTimeInterval(3600)
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Quando será sua live?", systemImage: "calendar").font(.title2.bold())
            Text(youtube.state.draft.title).font(.headline).lineLimit(2)
            HStack(alignment: .top, spacing: 24) {
                ScheduleCalendar(date: $date).frame(width: 260, height: 190)
                VStack(alignment: .leading, spacing: 14) {
                    DatePicker("Horário", selection: $date, displayedComponents: .hourAndMinute)
                    Text(date.formatted(date: .complete, time: .shortened)).font(.callout.bold()).fixedSize(horizontal: false, vertical: true)
                    Text("Fuso deste Mac: \(TimeZone.current.identifier)").font(.caption).foregroundStyle(.secondary)
                    Label(privacyName(youtube.state.draft.privacy), systemImage: "eye")
                    Text(youtube.account?.name ?? "").foregroundStyle(.secondary)
                }.frame(width: 240)
            }
            Text("Agendar cria o vídeo e o link no YouTube agora. No dia escolhido, abra Transmitir e selecione esta live. O envio não começa sozinho.").font(.callout).foregroundStyle(.secondary)
            if date <= Date() { Text("Escolha uma data e hora futuras.").foregroundStyle(.red) }
            HStack {
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Agendar no YouTube") {
                    youtube.editDraft { $0.scheduledAt = date }
                    youtube.flush()
                    onSchedule()
                }.buttonStyle(.borderedProminent).disabled(date <= Date() || !youtube.canEditDraft)
            }
        }.padding(24).frame(width: 560).background(Color(nsColor: .windowBackgroundColor))
            .onAppear { date = max(youtube.state.draft.scheduledAt, Date().addingTimeInterval(300)) }
    }
}

/// AppKit provides the native month grid while SwiftUI owns the shared date/time value.
private struct ScheduleCalendar: NSViewRepresentable {
    @Binding var date: Date
    final class Coordinator: NSObject {
        var parent: ScheduleCalendar
        init(_ parent: ScheduleCalendar) { self.parent = parent }
        @objc func changed(_ sender: NSDatePicker) {
            let calendar = Calendar.current
            let time = calendar.dateComponents([.hour, .minute], from: parent.date)
            parent.date = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: sender.dateValue) ?? sender.dateValue
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSDatePicker {
        let view = NSDatePicker()
        view.datePickerStyle = .clockAndCalendar
        view.drawsBackground = true
        view.backgroundColor = .controlBackgroundColor
        view.textColor = .labelColor
        view.datePickerElements = [.yearMonthDay]
        view.target = context.coordinator; view.action = #selector(Coordinator.changed(_:))
        view.minDate = Calendar.current.startOfDay(for: Date())
        return view
    }
    func updateNSView(_ view: NSDatePicker, context: Context) {
        context.coordinator.parent = self
        view.dateValue = date
    }
}
