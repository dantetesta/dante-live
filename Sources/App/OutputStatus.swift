/// The bridge can report overlapping flags while a connection is changing.
struct OutputStatus {
    enum Phase: String {
        case idle = "Parada"
        case starting = "Iniciando"
        case live = "Ao vivo"
        case reconnecting = "Reconectando"
        case stopping = "Finalizando"
    }

    let phase: Phase
    let code: Int
    private let detail: String

    init(_ output: [String: Any]) {
        if output.flag("stopping") { phase = .stopping }
        else if output.flag("reconnecting") { phase = .reconnecting }
        else if output.flag("started") { phase = .live }
        else if output.flag("starting") || output.flag("active") { phase = .starting }
        else if output.flag("busy") { phase = .stopping } // The bridge still has a stop worker.
        else { phase = .idle }
        code = Int(output.number("code"))
        detail = output.string("error")
    }

    // Signed OBS_OUTPUT_* codes from libobs/obs-defs.h. The bridge redacts stream errors.
    var message: String {
        switch code {
        case -8: return "Falha na codificação de áudio ou vídeo. Confira o codificador e a qualidade da saída."
        case -7: return "Espaço insuficiente no disco de destino."
        case -5: return "A conexão com o servidor foi interrompida. Verifique a rede e o servidor."
        case 0: return detail
        default: return detail.isEmpty ? "O motor não informou mais detalhes." : detail
        }
    }
}
