import SwiftUI

enum LiveDestinationChoice: String, CaseIterable {
    case youtube = "YouTube"
    case facebook = "Facebook Live"
    case both = "YouTube + Facebook"
    case manual = "RTMP / RTMPS"
    case manualAndFacebook = "RTMP + Facebook"

    init(_ document: LiveSettingsDocument) {
        switch document.facebookMode {
        case .only: self = .facebook
        case .additional: self = document.usesYouTube ? .both : .manualAndFacebook
        case nil: self = document.usesYouTube ? .youtube : .manual
        }
    }
    var usesYouTube: Bool { self == .youtube || self == .both }
    var facebookMode: FacebookMode? {
        switch self {
        case .facebook: return .only
        case .both, .manualAndFacebook: return .additional
        default: return nil
        }
    }
}

struct LiveDestinationPicker: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var settings: LiveSettingsModel
    var body: some View {
        Picker("Destinos", selection: Binding(get: { LiveDestinationChoice(settings.document) }, set: { choice in
            settings.selectDestinations(youtube: choice.usesYouTube, facebook: choice.facebookMode)
        })) {
            ForEach(LiveDestinationChoice.allCases, id: \.self) { choice in Text(choice.rawValue).tag(choice) }
        }.studioPicker().disabled(model.updateCheckBlocked || model.updateInstalling)
    }
}

struct DestinationBudget: View {
    let video: LiveVideoSettings
    let count: Int
    let upload: Double
    var body: some View {
        let needed = video.requiredUploadMbps(destinations: count)
        let low = upload > 0 && upload < needed
        VStack(alignment: .leading, spacing: 5) {
            Text("\(video.width) × \(video.height) • \(video.fps) fps • \(video.bitrate) kbps de vídeo por destino")
            Label("Upload sugerido com folga de 30%: \(needed, format: .number.precision(.fractionLength(1))) Mbps no total",
                  systemImage: low ? "exclamationmark.triangle" : "arrow.up.circle")
                .foregroundStyle(low ? Color.orange : Color.secondary)
            if low { Text("O upload informado está abaixo do sugerido. Confira sua conexão antes de iniciar.").foregroundStyle(.orange) }
            if video.facebookQualityWarning {
                Text("Confira a qualidade no Live Producer. Para testar, use o ajuste de 1080p a 30 fps na aba Facebook Live.")
                    .foregroundStyle(.orange)
            }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
    }
}

struct FacebookSetupView: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var settings: LiveSettingsModel
    var showDestinations = true
    private var locked: Bool { model.updateCheckBlocked || model.updateInstalling }
    var body: some View {
        Form {
            if showDestinations {
                Section("Onde transmitir") {
                    LiveDestinationPicker(model: model, settings: settings)
                    if settings.document.facebookMode == nil {
                        Text("O Facebook está fora da próxima transmissão. Selecione um destino que inclua o Facebook para ativá-lo.").foregroundStyle(.secondary)
                    }
                }
            }
            Section("Conexão com o Facebook") {
                Picker("Modo", selection: Binding(get: { settings.usesFacebookAPI }, set: settings.useFacebookAPI)) {
                    Text("RTMPS manual").tag(false)
                    Text("Conta da Página (API)").tag(true)
                }.studioPicker().disabled(locked)
                Link("Abrir o Facebook Live Producer", destination: URL(string: "https://www.facebook.com/live/producer/")!)
            }
            if settings.usesFacebookAPI {
                FacebookAccountView(account: settings.meta, model: model)
            } else {
                manualConnection
            }
            Section("Qualidade compartilhada") {
                DestinationBudget(video: settings.video, count: settings.document.destinationCount, upload: settings.document.uploadMbps)
                Button("Usar 1080p • 30 fps • 6.000 kbps • AAC 128") { settings.chooseFacebookQuality() }.disabled(locked)
            }
            if !settings.usesFacebookAPI {
                manualGuidance
            }
        }.formStyle(.grouped).onAppear { settings.loadFacebookKey() }
    }
    private var manualConnection: some View {
        Section("Servidor e chave") {
            Text("Escolha a Página ou o perfil, selecione o software de transmissão e confira o servidor. Cole a chave desta live abaixo.")
            TextField("Servidor RTMPS", text: Binding(get: { settings.facebookServer }, set: settings.editFacebookServer)).disabled(locked)
            if settings.facebookServer != FacebookSettings.defaultServer {
                Button("Restaurar servidor padrão") { settings.editFacebookServer(FacebookSettings.defaultServer) }.disabled(locked)
            }
            SecureField("Chave de transmissão", text: Binding(get: { settings.facebookKey }, set: settings.editFacebookKey)).disabled(locked)
            Toggle("Guardar no Acesso às Chaves deste Mac", isOn: Binding(get: {
                settings.document.facebook?.remember == true
            }, set: settings.rememberFacebookKey)).disabled(locked)
            Text("Guarde a chave apenas se ela for persistente. Caso contrário, ela vale só nesta sessão do Dante.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var manualGuidance: some View {
        Section("Antes de entrar no ar") {
            Text("Ajuste o título e o público no Facebook. Depois de iniciar o envio no Dante, confira a prévia no Live Producer e clique em Transmitir ao vivo se solicitado.")
            if let problem = settings.problem, !showDestinations { Text(problem).foregroundStyle(.red) }
        }
    }
}
