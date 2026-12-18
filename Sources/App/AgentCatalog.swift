import Foundation

private func object(_ properties: [String: Any] = [:], required: [String] = []) -> [String: Any] {
    ["type": "object", "properties": properties, "required": required, "additionalProperties": false]
}
private func string(_ description: String) -> [String: Any] { ["type": "string", "description": description] }
private func number(_ description: String) -> [String: Any] { ["type": "number", "description": description] }
private func integer(_ description: String) -> [String: Any] { ["type": "integer", "description": description] }

enum AgentCatalog {
    private static func tool(_ name: String, _ description: String, _ properties: [String: Any] = [:],
                             _ required: [String] = []) -> [String: Any] {
        ["name": name, "description": description, "inputSchema": object(properties, required: required)]
    }

    static let tools: [[String: Any]] = {
        let scene = string("Nome exato da cena")
        let source = string("Nome da fonte no perfil ativo")
        let profile = string("ID fornecido por profile_list")
        let index = integer("Posição iniciada em zero")
        let item: [String: Any] = ["scene": scene, "id": integer("ID do item nessa cena")]
        let flag = ["type": "boolean"]
        let settings: [String: Any] = ["type": "object", "additionalProperties": true]
        let confirm = ["type": "boolean", "const": true] as [String: Any]
        let choices = { (values: [String]) -> [String: Any] in ["type": "string", "enum": values] }
        let filter = string("Nome do filtro da fonte")
        let editorTools = [
            tool("profile_list", "Lista os perfis e o ID ativo, sem caminhos ou dados de conexão."),
            tool("profile_create", "Cria e ativa um perfil separado. copyCurrent copia a coleção de cenas e dispositivos atual. Por padrão começa vazio.",
                 ["name": string("Novo perfil"), "copyCurrent": flag], ["name"]),
            tool("profile_select", "Salva a coleção atual e carrega outro perfil. O histórico de desfazer é local ao perfil.", ["profileID": profile], ["profileID"]),
            tool("profile_rename", "Renomeia um perfil pelo ID.", ["profileID": profile, "newName": string("Novo nome")], ["profileID","newName"]),
            tool("profile_request_removal", "Solicita a confirmação nativa de remoção de um perfil inativo. Não remove sem ação da pessoa no Mac.",
                 ["profileID": profile], ["profileID"]),
            tool("display_list", "Lista monitores conectados por UUID, resolução e posição. Não retorna imagens nem títulos de janelas."),
            tool("studio_redo", "Refaz a edição desfeita no perfil atual."),
            tool("studio_mode", "Ativa ou desativa a edição em prévia do modo estúdio.", ["enabled": flag], ["enabled"]),
            tool("studio_take", "Aplica a prévia ao programa local com corte ou fade. Não inicia live.",
                 ["transition": choices(["cut","fade"]), "duration": integer("Duração do fade em ms, de 1 a 20000")], ["transition"]),
            tool("studio_panel", "Abre um painel nativo para a pessoa revisar e confirmar ações no aplicativo.",
                 ["panel": choices(["profiles","sources","chat","guests","broadcast","video","connection","youtube","status"])], ["panel"]),
            tool("canvas_set", "Ajusta a resolução e FPS do projeto local. As preferências de saída são separadas.",
                 ["width": integer("Largura par"), "height": integer("Altura par"), "fps": ["type":"integer","enum":[24,30,60]] as [String: Any]], ["width","height","fps"]),
            tool("scene_duplicate", "Duplica uma cena com referências às mesmas fontes.", ["scene": scene,"name": string("Nome da cópia")], ["scene","name"]),
            tool("scene_order", "Move uma cena na lista.", ["scene": scene,"index": index], ["scene","index"]),
            tool("scene_delete", "Remove uma cena com confirmação explícita. Preserva a última cena.", ["scene": scene,"confirm":confirm], ["scene","confirm"]),
            tool("source_rename", "Altera o nome da fonte em todas as cenas do perfil.", ["name":source,"newName":string("Novo nome")], ["name","newName"]),
            tool("item_remove", "Retira o item desta cena com confirmação explícita.", item.merging(["confirm":confirm]) { _,v in v }, ["scene","id","confirm"]),
            tool("item_lock", "Bloqueia ou desbloqueia a edição de um item.", item.merging(["locked":flag]) { _,v in v }, ["scene","id","locked"]),
            tool("item_layout", "Ajusta ao canvas, centraliza ou restaura as dimensões originais.",
                 item.merging(["mode":choices(["fit","center","native"])]) { _,v in v }, ["scene","id","mode"]),
            tool("camera_mask", "Define formato e enquadramento da câmera compartilhada. Use none para remover a máscara.",
                 ["name":source, "shape":choices(["none","square","oval","circle","rounded-square","rectangle","rounded"]),
                  "aspect":number("Proporção de 0,5 a 2,4"), "roundness":number("De 0 a 1"), "zoom":number("De 1 a 4"),
                  "panX":number("De -1 a 1"), "panY":number("De -1 a 1")], ["name","shape"]),
            tool("audio_set", "Controla o canal de áudio da fonte. A alteração vale em todas as cenas que a usam.",
                 ["name":source, "muted":flag, "gainDB":number("De -60 (silêncio) a +26 dB"), "syncMS":integer("Compensação de até uma hora"),
                  "tracks":integer("Máscara de trilhas de 0 a 63"), "monitoring":integer("0 desligado, 1 monitor, 2 monitor e saída")], ["name"]),
            tool("filter_types", "Lista filtros de imagem e áudio disponíveis para edição local."),
            tool("filter_add", "Adiciona um filtro da lista permitida.", ["name":source,"type":string("ID retornado por filter_types"),"filter":filter,"settings":settings], ["name","type","filter"]),
            tool("filter_update", "Ativa, desativa ou ajusta o filtro.", ["name":source,"filter":filter,"enabled":flag,"settings":settings], ["name","filter"]),
            tool("filter_remove", "Remove um filtro com confirmação explícita.", ["name":source,"filter":filter,"confirm":confirm], ["name","filter","confirm"])
        ]
        return editorTools + [
            ["name": "studio_overview", "description": "Lista cenas, cena selecionada e dimensões do canvas. Não revela configurações de transmissão.", "inputSchema": object()],
            ["name": "scene_items", "description": "Mostra os elementos e suas coordenadas em uma cena, sem credenciais nem configurações privadas.",
             "inputSchema": object(["scene": scene, "offset": integer("Posição inicial"), "limit": integer("Até 100 itens por página")], required: ["scene"])],
            ["name": "source_types", "description": "Lista os tipos de fontes permitidos, incluindo câmera, microfone, tela e QR Code.", "inputSchema": object()],
            ["name": "source_options", "description": "Mostra valores padrão e propriedades de um tipo de fonte permitido, incluindo opções de dispositivo.",
             "inputSchema": object(["type": string("ID retornado por source_types")], required: ["type"])],
            ["name": "scene_create", "description": "Cria uma cena vazia no projeto local. Disponível somente fora de uma transmissão.",
             "inputSchema": object(["name": string("Nome exclusivo da nova cena")], required: ["name"])],
            ["name": "scene_rename", "description": "Renomeia uma cena do projeto local.",
             "inputSchema": object(["scene": string("Nome atual"), "newName": string("Novo nome")], required: ["scene", "newName"])],
            ["name": "scene_select", "description": "Seleciona uma cena no editor. Disponível somente fora de uma transmissão.",
             "inputSchema": object(["scene": string("Nome exato da cena")], required: ["scene"])],
            ["name": "source_add", "description": "Adiciona uma fonte permitida; consulte source_types e source_options. Para screen_capture use display_uuid de display_list. Para dante_qrcode use qrType e qrValue. Respeita as permissões do macOS.",
             "inputSchema": object(["scene": string("Cena de destino"), "type": string("ID da fonte"), "name": string("Nome exclusivo"),
                                    "settings": ["type": "object", "description": "Configurações OBS da fonte", "additionalProperties": true]],
                                   required: ["scene", "type", "name", "settings"])],
            ["name": "source_update", "description": "Atualiza propriedades de uma fonte existente da lista permitida, incluindo câmera ou microfone. Não controla a transmissão.",
             "inputSchema": object(["name": string("Nome exato da fonte"), "settings": ["type": "object", "additionalProperties": true]], required: ["name", "settings"])],
            ["name": "source_reuse", "description": "Reutiliza numa cena uma fonte existente, inclusive câmera ou microfone configurados, preservando o UUID e controles compartilhados. Não cria outra captura.",
             "inputSchema": object(["scene": string("Cena de destino"), "name": string("Nome da fonte existente")], required: ["scene", "name"])],
            ["name": "item_transform", "description": "Posiciona, dimensiona proporcionalmente, gira ou recorta um elemento por ID. Campos omitidos mantêm o valor anterior.",
             "inputSchema": object(["scene": string("Cena"), "id": integer("ID retornado por scene_items"),
                                    "x": number("Posição horizontal em pixels"), "y": number("Posição vertical em pixels"),
                                    "scaleX": number("Escala horizontal"), "scaleY": number("Escala vertical"),
                                    "rotation": number("Graus"), "cropLeft": integer("Recorte esquerdo"),
                                    "cropRight": integer("Recorte direito"), "cropTop": integer("Recorte superior"),
                                    "cropBottom": integer("Recorte inferior")], required: ["scene", "id"])],
            ["name": "item_visibility", "description": "Mostra ou oculta um elemento da cena por ID.",
             "inputSchema": object(["scene": string("Cena"), "id": integer("ID do elemento"), "visible": ["type": "boolean"]], required: ["scene", "id", "visible"])],
            ["name": "item_order", "description": "Altera a posição de uma fonte na pilha da cena, de 0 até a última posição.",
             "inputSchema": object(["scene": string("Cena"), "id": integer("ID do elemento"), "index": integer("Nova posição na lista")], required: ["scene", "id", "index"])],
            ["name": "studio_undo", "description": "Desfaz a última edição do projeto local, se possível.", "inputSchema": object()]
        ]
    }()

    // The helper advertises and the application enforces the same closed contracts.
    static func validate(_ name: String, _ args: [String: Any]) throws {
        guard let schema = tools.first(where: { $0["name"] as? String == name })?["inputSchema"] as? [String: Any],
              let properties = schema["properties"] as? [String: Any],
              let required = schema["required"] as? [String], required.allSatisfy({ args[$0] != nil }),
              args.keys.allSatisfy({ properties[$0] != nil }) else {
            throw AgentWireError.message("Ferramenta ou argumentos inválidos.")
        }
        for (key, raw) in args {
            let rule = properties[key] as? [String: Any] ?? [:]
            let number = raw as? NSNumber
            let boolean = number.map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
            let valid: Bool
            switch rule["type"] as? String {
            case "boolean": valid = boolean && (rule["const"] == nil || number?.boolValue == true)
            case "integer": valid = !boolean && number.flatMap { Int(exactly: $0.doubleValue) } != nil
            case "number": valid = !boolean && number?.doubleValue.isFinite == true
            case "string": valid = raw is String
            case "object": valid = raw is [String: Any]
            default: valid = false
            }
            guard valid, (rule["enum"] as? NSArray)?.contains(raw) != false else {
                throw AgentWireError.message("Valor inválido para \(key).")
            }
        }
    }
}
