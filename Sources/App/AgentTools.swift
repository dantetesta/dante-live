import Foundation

/// The MCP surface is intentionally narrower than the engine's command API.
/// In particular, no output, guest, credential, or arbitrary command is exposed.
@MainActor
enum AgentTools {
    static let editableTypes: Set<String> = [
        "text_ft2_source_v2", "color_source_v3", "image_source", "dante_marquee",
        "dante_qrcode", "dante_audio_visualizer", "dante_youtube_chat", "dante_superchat",
        "macos-avcapture", "coreaudio_input_capture", "screen_capture", "dante_youtube_alert",
        "dante_browser_tab_audio"
    ]

    static func execute(_ name: String, arguments: [String: Any], model: StudioModel) throws -> [String: Any] {
        guard model.engine != nil else { throw StudioError.message("O estúdio ainda não está pronto.") }
        try AgentCatalog.validate(name, arguments)
        if name == "profile_list" {
            return ["selectedProfileID": model.selectedProfileID,
                    "profiles": model.profiles.map { ["id": $0.id, "name": $0.name] }]
        }
        if name == "display_list" { return ["displays": displays()] }
        if name == "filter_types" { return ["filters": filters(model)] }
        if name == "studio_overview" {
            return ["canvas": ["width": model.canvasWidth, "height": model.canvasHeight, "fps": model.state.number("fps")],
                    "profileID": model.selectedProfileID, "profile": model.selectedProfileName,
                    "studioMode": model.studioMode, "programScene": model.state.string("programScene"),
                    "canEdit": model.canSwitchProfile, "undoCount": model.undoCount, "redoCount": model.redoCount,
                    "selectedScene": model.sceneName, "live": model.active,
                    "scenes": model.scenes.map { ["name": $0.string("name"), "itemCount": $0.array("items").count] }]
        }
        if name == "scene_items" {
            let scene = try sceneName(arguments, model: model)
            let items = model.scenes.first { $0.string("name") == scene }?.array("items") ?? []
            let safeKeys = ["id", "name", "type", "sourceUUID", "audio", "x", "y", "scaleX", "scaleY", "width", "height", "rotation", "visible", "locked", "cropLeft", "cropRight", "cropTop", "cropBottom",
                            "volume", "muted", "tracks", "syncMS", "monitoring", "pendingPlacement", "awaitingVideo"]
            let offset = (arguments["offset"] as? NSNumber)?.intValue ?? 0
            let limit = (arguments["limit"] as? NSNumber)?.intValue ?? 100
            guard (0...items.count).contains(offset), (1...100).contains(limit) else {
                throw StudioError.message("Informe uma posição válida e um limite de 1 a 100 itens.")
            }
            var page = items.dropFirst(offset).prefix(limit).map { item -> [String: Any] in
                var result = item.filter { safeKeys.contains($0.key) }
                result["filters"] = item.array("filters").map { $0.filter { ["name","type","enabled"].contains($0.key) } }
                result["cameraMask"] = item.object("cameraMask").filter { maskFields.contains($0.key) }
                return result
            }
            // Leave space for the response envelope even with many named filters.
            while page.count > 1 && jsonString(["items":page]).utf8.count > AgentWire.maxMessage - 1024 {
                page.removeLast(page.count / 2)
            }
            var result: [String: Any] = ["scene":scene,"items":page,"total":items.count]
            if offset + page.count < items.count { result["nextOffset"] = offset + page.count }
            return result
        }
        if name == "source_types" {
            return ["sources": model.catalog.array("sources")
                .filter { editableTypes.contains($0.string("id")) }
                .map { ["id": $0.string("id"), "name": $0.string("name")] }]
        }
        if name == "source_options" {
            let type = try text(arguments, "type")
            guard editableTypes.contains(type), model.catalog.array("sources").contains(where: { $0.string("id") == type }) else {
                throw StudioError.message("Tipo de fonte indisponível para o MCP.")
            }
            if type == "screen_capture" {
                return ["type": type, "settings": ["type": 0, "hide_obs": true, "show_cursor": true] as [String: Any],
                        "required": ["display_uuid"], "displays": displays()]
            }
            if type == "dante_qrcode" {
                return ["type": type, "settings": ["qrType":"url", "qrValue":"", "qrStyle":"square"],
                        "allowedTypes": ["url","text"], "properties": ["qrInk","qrBackground","qrLogo"]]
            }
            let details = model.properties(type: type)
            if type == "macos-avcapture" || type == "coreaudio_input_capture" {
                return ["type":type, "settings":details.object("settings"), "properties":details.array("properties"),
                        "devices":deviceOptions(type)]
            }
            return ["type": type, "settings": details.object("settings"), "properties": details.array("properties")]
        }

        guard model.canSwitchProfile else {
            throw StudioError.message("Edição pausada durante transmissão, preparação, confirmação, contagem, sala de convidados, atualização ou recuperação.")
        }
        switch name {
        case "scene_create":
            let value = try text(arguments, "name")
            try run(model, "scene.create", ["name": value])
            return ["created": value]
        case "scene_rename":
            let scene = try sceneName(arguments, model: model)
            let value = try text(arguments, "newName")
            try run(model, "scene.rename", ["scene": scene, "name": value])
            return ["scene": value]
        case "scene_select":
            let scene = try sceneName(arguments, model: model)
            try run(model, "scene.select", ["scene": scene, "studio": model.studioMode], undo: false)
            model.selectedItem = nil
            return ["selectedScene": scene]
        case "source_add":
            let scene = try sceneName(arguments, model: model)
            let type = try text(arguments, "type")
            guard editableTypes.contains(type), model.catalog.array("sources").contains(where: { $0.string("id") == type }) else {
                throw StudioError.message("Tipo de fonte indisponível para o MCP. Consulte source_types.")
            }
            let source = try text(arguments, "name")
            let settings = try sourceSettings(arguments, type: type, model: model)
            try run(model, "source.add", ["scene": scene, "type": type, "name": source, "settings": settings])
            return try addedItem(in: scene, source: source, model: model)
        case "source_update":
            let source = try text(arguments, "name")
            let item = try sourceItem(source, in: model)
            let type = item.string("type")
            guard editableTypes.contains(type) else { throw StudioError.message("Fonte não editável.") }
            let values = try sourceSettings(arguments, type: type, model: model, existing: source)
            try run(model, "source.update", ["name": source, "settings": values])
            return ["updated": source]
        case "source_reuse":
            let scene = try sceneName(arguments, model: model)
            let source = try text(arguments, "name")
            guard !model.guests.managedSourceNames.contains(source),
                  model.scenes.flatMap({ $0.array("items") }).contains(where: {
                      $0.string("name") == source &&
                      ($0.number("width") > 0 || $0.flag("awaitingVideo") || $0.flag("audio"))
                  }) else { throw StudioError.message("Fonte existente não encontrada ou indisponível para reutilização.") }
            try run(model, "source.reuse", ["scene": scene, "name": source])
            return try addedItem(in: scene, source: source, model: model)
        case "item_transform":
            let scene = try sceneName(arguments, model: model)
            let id = try itemID(arguments, scene: scene, model: model)
            var payload: [String: Any] = ["scene": scene, "id": id]
            for key in ["x", "y", "scaleX", "scaleY", "rotation", "cropLeft", "cropRight", "cropTop", "cropBottom"] {
                guard let raw = arguments[key] else { continue }
                guard let number = raw as? NSNumber, number.doubleValue.isFinite else { throw StudioError.message("Valor inválido para \(key).") }
                let value = number.doubleValue
                let limit: ClosedRange<Double> = key.hasPrefix("crop") ? 0...8192 : key.hasPrefix("scale") ? 0.01...64 : key == "rotation" ? -3600...3600 : -32768...32768
                guard limit.contains(value) else { throw StudioError.message("Valor fora do limite para \(key).") }
                payload[key] = number
            }
            guard payload.count > 2 else { throw StudioError.message("Informe ao menos uma coordenada, escala, rotação ou recorte.") }
            try run(model, "item.transform", payload)
            return ["scene": scene, "id": id]
        case "item_visibility":
            let scene = try sceneName(arguments, model: model)
            let id = try itemID(arguments, scene: scene, model: model)
            guard let visible = arguments["visible"] as? Bool else { throw StudioError.message("Informe visible como verdadeiro ou falso.") }
            try run(model, "item.visible", ["scene": scene, "id": id, "value": visible])
            return ["scene": scene, "id": id, "visible": visible]
        case "item_order":
            let scene = try sceneName(arguments, model: model)
            let id = try itemID(arguments, scene: scene, model: model)
            guard let raw = arguments["index"] as? NSNumber else { throw StudioError.message("Informe index.") }
            let count = model.scenes.first { $0.string("name") == scene }?.array("items").count ?? 0
            let index = raw.intValue
            guard (0..<count).contains(index) else { throw StudioError.message("Posição fora da lista de fontes.") }
            try run(model, "item.order", ["scene": scene, "id": id, "index": index])
            return ["scene": scene, "id": id, "index": index]
        case "studio_undo":
            let before = model.undoCount
            guard before > 0 else { throw StudioError.message("Não há alteração para desfazer.") }
            model.undo()
            guard model.undoCount < before else { throw StudioError.message(model.error ?? "Não foi possível desfazer.") }
            return ["undone": true]
        default:
            return try edit(name, args: arguments, model: model)
        }
    }

    private static func addedItem(in scene: String, source: String, model: StudioModel) throws -> [String: Any] {
        // obs_scene_add appends a new item even if the scene already contains this source.
        guard let item = model.scenes.first(where: { $0.entryName == scene })?.array("items").last,
              item.entryName == source, item.sceneItemID > 0 else {
            throw StudioError.message("Não foi possível confirmar o novo item. Consulte scene_items antes de repetir a operação.")
        }
        return ["scene": scene, "name": source, "id": item.sceneItemID]
    }

    static func run(_ model: StudioModel, _ operation: String, _ payload: [String: Any], undo: Bool = true) throws {
        guard model.command(operation, payload, undo: undo) else { throw StudioError.message(model.error ?? "O motor recusou a edição.") }
        model.notice = "IA local • \(operation)"
    }

    static func text(_ args: [String: Any], _ key: String) throws -> String {
        guard let raw = args[key] as? String else { throw StudioError.message("Informe \(key).") }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 80, value.rangeOfCharacter(from: .controlCharacters) == nil else { throw StudioError.message("\(key) deve ter de 1 a 80 caracteres em uma linha.") }
        return value
    }

    static func sceneName(_ args: [String: Any], model: StudioModel) throws -> String {
        let value = try text(args, "scene")
        guard model.scenes.contains(where: { $0.string("name") == value }) else { throw StudioError.message("Cena não encontrada.") }
        return value
    }

    static func itemID(_ args: [String: Any], scene: String, model: StudioModel) throws -> Int64 {
        guard let number = args["id"] as? NSNumber else { throw StudioError.message("Informe o id do elemento.") }
        let id = number.int64Value
        guard model.scenes.first(where: { $0.string("name") == scene })?.array("items").contains(where: { $0.sceneItemID == id }) == true else {
            throw StudioError.message("Elemento não encontrado nesta cena.")
        }
        return id
    }

    static func settings(_ args: [String: Any]) throws -> [String: Any] {
        guard let value = args["settings"] as? [String: Any] else { throw StudioError.message("Informe settings como objeto JSON.") }
        guard JSONSerialization.isValidJSONObject(value), jsonString(value).utf8.count < 16 * 1024 else { throw StudioError.message("Configuração inválida ou grande demais.") }
        try validateNoInlineSecrets(value)
        return value
    }
}
