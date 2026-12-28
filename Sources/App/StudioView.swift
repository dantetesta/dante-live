import SwiftUI
import AppKit

struct StudioView: View {
    @ObservedObject var model: StudioModel
    @AppStorage("DanteLive.showScenesSidebar") private var showScenes = true
    @AppStorage("DanteLive.showPropertiesSidebar") private var showProperties = true
    @LegacyState private var compactSidebar: StudioSidebar?
    @LegacyState private var sceneWidth: CGFloat = 210
    @LegacyState private var propertyWidth: CGFloat = 302
    var body: some View {
        GeometryReader { geometry in
            workspace(StudioLayout(size: geometry.size))
        }
        .frame(minWidth: StudioLayout.minimum.width, minHeight: StudioLayout.minimum.height)
        .background(StudioBackdrop())
        .tint(.teal)
        .background(GuestRoomChatWindowPresenter(guests: model.guests))
        .studioPanel(isPresented: $model.showingAdd, title: "Adicionar à cena", onDismiss: {
            if !model.cameraSourceName.isEmpty { model.showingCamera = true }
        }) { AddSourceView(model: model) }
        .studioPanel(isPresented: $model.showingProfiles, title: "Perfis de produção") { ProductionProfilesView(model: model) }
        .studioPanel(isPresented: $model.showingCamera, title: "Configurar câmera", onDismiss: {
            model.cameraSourceName = ""; model.inspectorRevision += 1
        }) { CameraSetupView(model: model, sourceName: model.cameraSourceName) }
        .studioPanel(item: $model.pendingLive, title: "Confirmar transmissão") { launch in LiveConfirmationView(model: model, launch: launch) }
        .studioPanel(isPresented: $model.showingLiveLibrary, title: "Minhas lives", onDismiss: { model.liveLibraryDismissed() }) {
            YouTubeLibraryView(youtube: model.youtube, forTransmission: true) { model.continueFromLiveLibrary() }
        }
        .studioPanel(isPresented: $model.showingChat, title: "Chat e destaques") { ChatControlView(studio: model, chat: model.youtube.chat) }
        .studioPanel(isPresented: $model.showingGuests, title: "Participantes") { GuestsView(guests: model.guests, studio: model) }
        .studioPanel(isPresented: $model.showingOutput, title: "Configurações da live", sizing: OutputSettingsView.panelSize, onDismiss: { model.liveLibraryDismissed() }) { OutputSettingsView(model: model) }
        .studioPanel(isPresented: $model.showingProperties, title: "Propriedades", onDismiss: { model.inspectorRevision += 1 }) {
            VStack(spacing: 0) {
                InspectorView(model: model)
                Divider()
                HStack { Spacer(); Button("Fechar") { model.showingProperties = false }.keyboardShortcut(.cancelAction) }.padding(14)
            }.frame(width: 480, height: 650)
        }
        .studioPanel(isPresented: $model.showingFilters, title: "Filtros") { FilterView(model: model) }
        .alert("Dante Live", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) { Button("Entendi") { model.error = nil } } message: { Text(model.error ?? "") }
    }

    private func workspace(_ layout: StudioLayout) -> some View {
        let left = layout.shows(.scenes, preferred: showScenes, selection: compactSidebar)
        let right = layout.shows(.properties, preferred: showProperties, selection: compactSidebar)
        let rails = StudioRails(layout: layout, left: left, right: right, sceneWidth: sceneWidth, propertyWidth: propertyWidth)
        return VStack(spacing: 0) {
            topBar(layout)
            CountdownBanner(countdown: model.countdown)
            YouTubeStatusBanner(youtube: model.youtube)
            if model.primaryStreaming { LiveShareBanner(youtube: model.youtube) }
            if let message = model.pendingUpdateMessage { Label(message, systemImage: "arrow.down.circle.fill").font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Color.orange.opacity(0.15)) }
            if !model.microphoneWarnings.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "mic.slash.fill").font(.title2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("ATENÇÃO • MICROFONE SEM ÁUDIO").font(.headline)
                        Text(model.microphoneWarnings.joined(separator: ", ") + " • sem sinal há pelo menos 30 segundos. Confira bateria, conexão e dispositivo.")
                    }
                    Spacer()
                    Button { model.dismissMicrophoneWarnings() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                        .buttonStyle(.plain).foregroundStyle(.white)
                        .help("Dispensar este aviso até o sinal voltar e falhar novamente")
                        .accessibilityLabel("Fechar aviso de microfone sem áudio")
                }.padding(14).foregroundStyle(.white).background(Color.red)
                .accessibilityElement(children: .combine)
            }
            Divider()
            HStack(spacing: 0) {
                if left {
                    sceneSidebar {
                        if layout.compact { compactSidebar = nil } else { showScenes = false }
                    }.studioPanelSurface().padding(6)
                        .frame(width: rails.scenes)
                }
                else { collapsedSidebar(title: "Mostrar cenas", icon: "sidebar.left") {
                    if layout.compact { compactSidebar = .scenes } else { showScenes = true }
                } }
                StudioRailDivider(side: .scenes, width: rails.scenes, limits: rails.sceneRange, preference: $sceneWidth)
                CanvasPanelSplit {
                    VStack(spacing: 0) {
                        HStack {
                            Label(model.studioMode ? "PRÉVIA" : "CANVAS", systemImage: "rectangle.inset.filled")
                            Text(model.sceneName).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text("\(Int(model.canvasWidth)) × \(Int(model.canvasHeight))").monospacedDigit().foregroundStyle(.secondary)
                        }.font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, layout.short ? 5 : 10)
                        HStack(spacing: 1) {
                            CanvasView(model: model)
                            if model.studioMode { CanvasView(model: model, program: true) }
                        }
                        HStack {
                            Text(model.selectedName.isEmpty ? "Selecione uma fonte para editar" : model.guests.displayName(for:model.selectedName)).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if model.studioMode {
                                Button("Corte") { _ = model.command("scene.take", ["scene": model.sceneName, "transition": "cut"], undo: false) }.studioAction()
                                Button("Transição") { model.take() }.keyboardShortcut(.space, modifiers: []).studioAction(prominent: true)
                            }
                        }.padding(.horizontal, 10).padding(.vertical, layout.short ? 4 : 8)
                    }.frame(minWidth: 412, maxHeight: .infinity)
                } controls: {
                    HSplitView {
                        sourcePanel.frame(minWidth: 198)
                        MixerView(model: model).frame(minWidth: 202)
                    }.frame(maxHeight: .infinity)
                }.frame(minWidth: 412)
                StudioRailDivider(side: .properties, width: rails.properties, limits: rails.propertyRange, preference: $propertyWidth)
                if right {
                    InspectorView(model: model, onCollapse: {
                        if layout.compact { compactSidebar = nil } else { showProperties = false }
                    }).studioPanelSurface().padding(6)
                        .frame(width: rails.properties)
                }
                else { collapsedSidebar(title: "Mostrar propriedades", icon: "sidebar.right") {
                    if layout.compact { compactSidebar = .properties } else { showProperties = true }
                } }
            }.coordinateSpace(name: "studioWorkspace")
            Divider()
            statusBar
        }
    }

    private func topBar(_ layout: StudioLayout) -> some View {
        StudioGlassGroup {
            HStack(spacing: layout.compact ? 8 : 14) {
                topBarIdentity(layout)
                Spacer(minLength: 4)
                if layout.showPartner {
                    PartnerCarouselView().frame(width: 400, height: 55)
                    Spacer(minLength: 4)
                }
                topBarActions(compact: layout.compact).fixedSize()
            }
        }
        .padding(.horizontal, layout.compact ? 10 : 16)
        .padding(.vertical, layout.short ? 6 : 10)
    }

    private func topBarIdentity(_ layout: StudioLayout) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: NSImage(named: NSImage.applicationIconName) ?? NSImage())
                .resizable().interpolation(.high).scaledToFit().frame(width: layout.compact ? 30 : 38, height: layout.compact ? 30 : 38)
                .accessibilityHidden(true)
            if layout.showBrand {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Dante Live").font(.headline.bold())
                    Text("Estúdio • \(appVersion)").font(.caption2).foregroundStyle(.secondary)
                }.fixedSize()
            }
            Menu {
                ForEach(model.profiles.sorted(by: { $0.lastOpened > $1.lastOpened })) { profile in
                    Button {
                        model.selectProfile(profile.id)
                    } label: {
                        if profile.id == model.selectedProfileID { Label(profile.name, systemImage: "checkmark") }
                        else { Text(profile.name) }
                    }
                }
                Divider()
                Button("Novo perfil…", systemImage: "plus") { model.askName(title: "Novo perfil de produção") { model.createProfile(name: $0) } }
                Button("Gerenciar perfis…", systemImage: "square.stack.3d.up") { model.showingProfiles = true }
            } label: {
                Label(model.selectedProfileName, systemImage: "square.stack.3d.up")
                    .lineLimit(1)
                    .frame(maxWidth: layout.compact ? 128 : 174)
            }
            .studioMenu().controlSize(layout.compact ? .regular : .large)
            .frame(maxWidth: layout.compact ? 158 : 202)
            .disabled(!model.canSwitchProfile)
            .help("Trocar o conjunto de cenas. O último perfil usado abre automaticamente.")
        }
    }
    private func topBarActions(compact: Bool) -> some View {
        HStack(spacing: compact ? 8 : 12) {
            if compact {
                Button { model.setStudio(!model.studioMode) } label: {
                    Label("Modo estúdio", systemImage: model.studioMode ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                        .labelStyle(.iconOnly)
                }.studioIconAction(prominent: model.studioMode).help("Modo estúdio")
                    .accessibilityValue(model.studioMode ? "Ativado" : "Desativado")
            } else {
                Toggle("Modo estúdio", isOn: Binding(get: { model.studioMode }, set: { model.setStudio($0) }))
                    .toggleStyle(.switch).controlSize(.regular).fixedSize()
            }
            HStack(spacing: 6) {
                tool("Desfazer", "arrow.uturn.backward") { model.undo() }
                    .disabled(model.undoCount == 0 || model.active || model.guests.inUse)
                tool("Refazer", "arrow.uturn.forward") { model.redo() }
                    .disabled(model.redoCount == 0 || model.active || model.guests.inUse)
            }
            HStack(spacing: 6) {
                tool("Chat e Super Chats do YouTube", "bubble.left.and.bubble.right") { model.showingChat = true }
                tool("Convidar participantes", "person.badge.plus") { model.showingGuests = true }
                Button { model.guests.chatOpen.toggle() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "bubble.left.and.text.bubble.right")
                        if !compact { Text("Conversa") }
                        if model.guests.unreadChatCount > 0 {
                            Text(model.guests.unreadChatCount > 99 ? "99+" : String(model.guests.unreadChatCount))
                                .font(.caption.bold()).monospacedDigit().padding(.horizontal, 5)
                                .background(.teal.opacity(0.24), in: Capsule())
                        }
                    }.lineLimit(1)
                }.studioAction(prominent: model.guests.chatOpen).help("Conversa privada dos participantes")
                    .accessibilityLabel("Conversa dos participantes")
                    .accessibilityValue("\(model.guests.unreadChatCount) não lidas")
            }
            tool("Configurações da live", "slider.horizontal.3") { model.showingOutput = true }
            Button {
                if model.streaming { model.confirmEndLive() } else { model.beginLive() }
            } label: {
                Label(model.streaming ? "Encerrar live" : "Transmitir",
                      systemImage: model.streaming ? "stop.fill" : "antenna.radiowaves.left.and.right")
                    .fontWeight(.semibold)
            }.controlSize(.large).studioAction(prominent: true).tint(model.streaming ? .red : .teal)
                .disabled(model.preparingLive || model.updateInstalling)
        }.controlSize(compact ? .regular : .large)
    }
    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(minWidth: 15, minHeight: 15)
        }.studioIconAction().help(title).accessibilityLabel(title)
    }
    private func collapsedSidebar(title: String, icon: String, action: @escaping () -> Void) -> some View {
        VStack {
            Button(action: action) { Image(systemName: icon) }
                .studioIconAction()
                .help(title).accessibilityLabel(title).padding(.top, 6)
            Spacer()
        }
            .frame(width: 32).frame(maxHeight: .infinity)
    }
    private func sceneSidebar(collapse: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Cenas").font(.headline)
                Spacer()
                StudioGlassGroup {
                    HStack(spacing: 6) {
                        tool("Recolher cenas", "sidebar.left", action: collapse)
                        tool("Criar cena", "plus") {
                            model.askName(title: "Nova cena") { _ = model.command("scene.create", ["name": $0]) }
                        }
                    }
                }
            }.padding(12)
            SceneParticipantSplit(guests: model.guests, studio: model) {
            List {
                ForEach(Array(model.scenes.enumerated()), id: \.offset) { index, scene in
                    Button { model.selectScene(scene.string("name")) } label: {
                        HStack(spacing: 10) {
                            Text(String(format: "%02d", index + 1)).font(.caption.monospaced()).foregroundStyle(.secondary)
                            Text(scene.string("name")).lineLimit(2)
                            Spacer(minLength: 0)
                            if scene.string("name") == model.state.string("programScene") { Circle().fill(.red).frame(width: 6, height: 6) }
                        }.padding(.vertical, 7).padding(.horizontal, 4).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .studioSelection(scene.string("name") == model.sceneName)
                        .listRowBackground(Color.clear)
                        .contextMenu {
                            Button("Renomear") { model.askName(title: "Renomear cena", initial: scene.string("name")) { _ = model.command("scene.rename", ["scene": scene.string("name"), "name": $0]) } }
                            Button("Duplicar") { model.askName(title: "Duplicar cena", initial: scene.string("name") + " cópia") { _ = model.command("scene.duplicate", ["scene": scene.string("name"), "name": $0]) } }
                            Button("Mover para cima") { _ = model.command("scene.order", ["scene": scene.string("name"), "index": max(0, index - 1)]) }
                            Button("Mover para baixo") { _ = model.command("scene.order", ["scene": scene.string("name"), "index": min(model.scenes.count - 1, index + 1)]) }
                            Divider()
                            Button("Excluir", role: .destructive) { model.confirm("Excluir esta cena?") { _ = model.command("scene.delete", ["scene": scene.string("name")]) } }
                        }
                }
            }.listStyle(.sidebar).scrollContentBackground(.hidden)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Label("Coleção de cenas", systemImage: "square.stack.3d.up").font(.caption.weight(.semibold))
                StudioGlassGroup {
                    HStack(spacing: 6) {
                        Button("Abrir…") { model.importProject() }
                        Button("Exportar…") { model.exportProject() }
                    }.controlSize(.small).studioAction()
                }
                Text(model.preserveFailedProject ? "Salvamento pausado: exporte sua recuperação" : "Salvamento automático local").font(.caption2).foregroundStyle(model.preserveFailedProject ? .orange : .secondary)
            }.padding(12)
        }
    }
    var sourcePanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Fontes").font(.headline); Spacer()
                StudioGlassGroup {
                    HStack(spacing: 6) {
                        tool("Adicionar fonte", "plus") { model.showingAdd = true }
                        tool("Remover fonte", "minus") { model.removeSelected() }.disabled(model.selected == nil)
                    }
                }
            }.padding(12)
            if model.listedSources.isEmpty { ContentUnavailableView("Sua cena começa aqui", systemImage: "rectangle.stack.badge.plus", description: Text(model.items.isEmpty ? "Adicione uma imagem, câmera, tela ou outra fonte." : "Os convidados estão no painel Participantes, abaixo das cenas.")) }
            else { SourceListView(model: model) }
        }
    }
    var statusBar: some View {
        HStack(spacing: 16) {
            Circle().fill(model.engine == nil ? Color.red : Color.green).frame(width: 6, height: 6)
            Text(model.notice).lineLimit(1)
            Spacer()
            if model.streaming {
                Button { model.outputTab = "status"; model.showingOutput = true } label: {
                    Label(model.streamStatus, systemImage: "dot.radiowaves.left.and.right").foregroundStyle(.red).monospacedDigit()
                }.buttonStyle(.plain).layoutPriority(1).help("Ver estado e controlar cada destino")
            }
            Text(String(format: "%.1f FPS", model.state.object("stats").number("activeFPS"))).monospacedDigit()
            Text("\(Int(model.state.object("stats").number("renderSkipped"))) quadros perdidos").monospacedDigit()
            Text(model.state.string("backend", "libobs")).lineLimit(1).layoutPriority(-1)
        }.font(.caption2).foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 14).padding(.vertical, 7)
    }
}

func iconForSource(_ type: String) -> String {
    if ["dante_youtube_chat", "dante_superchat"].contains(type) { return "text.bubble" }
    if type.contains("audio") { return "mic" }
    if type.contains("capture") { return type.contains("screen") || type.contains("display") || type.contains("window") ? "display" : "video" }
    if type.contains("image") { return "photo" }
    if type.contains("text") { return "textformat" }
    if type.contains("ffmpeg") { return "film" }
    return "square.on.square"
}

struct CountdownBanner: View {
    @ObservedObject var countdown: LiveCountdown
    var body: some View {
        if let remaining = countdown.remaining {
            HStack {
                Text("A live começa em \(remaining)…").font(.title2.bold()).monospacedDigit()
                Spacer()
                Button("Cancelar início") { countdown.cancel() }
            }.padding(16).background(Color.teal.opacity(0.15))
        }
    }
}

struct LiveShareBanner: View {
    @ObservedObject var youtube: YouTubeModel
    @LegacyState private var copied = false
    var body: some View {
        if let live = youtube.liveShare {
            HStack(spacing: 12) {
                Image(systemName: "link.circle.fill").font(.title2).foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 3) {
                    Text(live.title).font(.callout.weight(.semibold)).lineLimit(1)
                    HStack(spacing: 8) {
                        Link(live.url.absoluteString, destination: live.url).lineLimit(1)
                        if live.privacy == "private" { Text("Privada • acesso restrito").foregroundStyle(.orange) }
                        else if !youtube.remoteLive { Text("Aguardando YouTube").foregroundStyle(.secondary) }
                    }.font(.caption)
                }
                Spacer(minLength: 4)
                Button {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(live.url.absoluteString, forType: .string)
                } label: { Label(copied ? "Link copiado" : "Copiar link da live", systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .accessibilityLabel("Copiar link da live \(live.title)")
                    .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(3)); if !Task.isCancelled { copied = false } } }
            }.padding(.horizontal, 16).padding(.vertical, 10).background(Color.teal.opacity(0.08))
            .onChange(of: live.url) { _, _ in copied = false }
        }
    }
}
