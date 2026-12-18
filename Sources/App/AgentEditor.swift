import AppKit
import CoreGraphics
import AVFoundation
import CoreAudio

extension AgentTools {
    static let maskFields = ["shape","aspect","roundness","zoom","panX","panY"]
    // Exclude network and file-loading filters, internal masks, and the mixer's protection chain.
    private static let permittedFilters: Set<String> = [
        "color_filter", "color_filter_v2", "color_key_filter", "color_key_filter_v2",
        "chroma_key_filter", "chroma_key_filter_v2", "crop_filter", "sharpness_filter",
        "sharpness_filter_v2", "scroll_filter", "gain_filter", "limiter_filter", "compressor_filter",
        "expander_filter", "noise_gate_filter", "noise_suppress_filter", "noise_suppress_filter_v2",
        "invert_polarity_filter", "upward_compressor_filter", "basic_eq_filter"
    ]

    static func filters(_ model: StudioModel) -> [[String: Any]] {
        model.catalog.array("filters").filter { permittedFilters.contains($0.string("id")) }
            .map { $0.filter { ["id","name","flags"].contains($0.key) } }
    }

    // Enumerate devices only after the corresponding macOS grant. No capture session is opened.
    static func deviceOptions(_ type: String) -> [[String: String]] {
        if type == "macos-avcapture" {
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return [] }
            return CameraDevices.discover().map { ["device": $0.id, "device_name": $0.name] }
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return [] }
        var devices = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDevices,
                                                 mScope:kAudioObjectPropertyScopeGlobal, mElement:kAudioObjectPropertyElementMain)
        var bytes: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system,&devices,0,nil,&bytes) == noErr, bytes > 0 else { return [] }
        var ids = [AudioDeviceID](repeating:0,count:Int(bytes)/MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system,&devices,0,nil,&bytes,&ids) == noErr else { return [] }
        return ids.compactMap { id in
            var streams = AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyStreams,
                                                      mScope:kAudioDevicePropertyScopeInput, mElement:kAudioObjectPropertyElementMain)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id,&streams,0,nil,&size) == noErr, size > 0 else { return nil }
            func property(_ key: AudioObjectPropertySelector) -> String? {
                var address = AudioObjectPropertyAddress(mSelector:key,mScope:kAudioObjectPropertyScopeGlobal,
                                                         mElement:kAudioObjectPropertyElementMain)
                var value: Unmanaged<CFString>?
                var length = UInt32(MemoryLayout.size(ofValue:value))
                guard AudioObjectGetPropertyData(id,&address,0,nil,&length,&value) == noErr, let value else { return nil }
                return value.takeRetainedValue() as String
            }
            guard let uid = property(kAudioDevicePropertyDeviceUID),
                  let name = property(kAudioObjectPropertyName) else { return nil }
            return ["device_id":uid,"name":name]
        }
    }

    static func displays() -> [[String: Any]] {
        NSScreen.screens.enumerated().compactMap { index, screen -> [String: Any]? in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(id.uint32Value)?.takeRetainedValue(),
                  let mode = CGDisplayCopyDisplayMode(id.uint32Value) else { return nil }
            return ["display_uuid": CFUUIDCreateString(nil, uuid) as String,
                    "index": index + 1, "main": CGDisplayIsMain(id.uint32Value) != 0,
                    "width": mode.pixelWidth, "height": mode.pixelHeight]
        }
    }

    static func sourceItem(_ name: String, in model: StudioModel) throws -> [String: Any] {
        guard !model.guests.managedSourceNames.contains(name),
              let item = model.scenes.lazy.flatMap({ $0.array("items") }).first(where: { $0.string("name") == name }),
              !item.string("type").hasPrefix("dante_guest") else { throw StudioError.message("Fonte indisponível para edição.") }
        return item
    }

    static func monitorSettings(_ requested: [String: Any], available: [[String: Any]],
                                authorized: Bool, creating: Bool) throws -> [String: Any] {
        var values = requested
        // Never let an absent or stale target fall through to the default screen.
        guard Set(values.keys).isSubset(of: ["type","display_uuid","show_cursor","hide_obs"]),
              let uuid = values["display_uuid"] as? String,
              available.contains(where: { $0.string("display_uuid") == uuid }),
              values["type"] == nil || ((values["type"] as? NSNumber).map { CFGetTypeID($0) != CFBooleanGetTypeID() && $0.doubleValue == 0 } ?? false) else {
            throw StudioError.message("Escolha um display_uuid atual em display_list. Somente a captura de monitor é aceita.")
        }
        for key in ["show_cursor","hide_obs"] where values[key] != nil {
            guard let n = values[key] as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else {
                throw StudioError.message("Opção de monitor inválida.")
            }
        }
        guard authorized else {
            throw StudioError.message("Autorize a captura de tela do Dante Live no macOS antes de usar o monitor por MCP.")
        }
        values["type"] = 0
        if creating {
            if values["show_cursor"] == nil { values["show_cursor"] = true }
            if values["hide_obs"] == nil { values["hide_obs"] = true }
        }
        return values
    }

    static func sourceSettings(_ args: [String: Any], type: String, model: StudioModel,
                               existing: String? = nil) throws -> [String: Any] {
        var values = try settings(args)
        if type == "screen_capture" {
            return try monitorSettings(values, available:displays(), authorized:CGPreflightScreenCaptureAccess(),
                                       creating:existing == nil)
        } else if type == "dante_qrcode" {
            // Derive payload and raster together. Never accept a caller-supplied preview.
            let keys = ["qrType","qrValue","qrStyle","qrInk","qrBackground","qrLogo"]
            guard Set(values.keys).isSubset(of: keys) else { throw StudioError.message("Use qrType e qrValue para gerar o QR Code.") }
            if let existing {
                let saved = model.properties(name: existing).object("settings")
                guard saved.string("qrType") != "pix" else { throw StudioError.message("Edite o QR Pix no estúdio.") }
                values = saved.filter { keys.contains($0.key) }.merging(values) { _, new in new }
            }
            guard ["text","url"].contains(values.string("qrType")) else { throw StudioError.message("Escolha url ou text para o QR Code.") }
            let artwork = try QRArtwork.generate(values)
            values["qrPayload"] = artwork.payload
            values["imagePNG"] = artwork.png.base64EncodedString()
        } else if type == "image_source", existing == nil || values["file"] != nil {
            let path = values.string("file")
            guard path.hasPrefix("/"), FileManager.default.isReadableFile(atPath: path),
                  (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                throw StudioError.message("Informe o caminho absoluto de uma imagem local legível.")
            }
        }
        return values
    }

    private static func checked(_ args: [String: Any], _ key: String, _ range: ClosedRange<Double>) throws -> Double {
        guard let n = args[key] as? NSNumber, range.contains(n.doubleValue) else {
            throw StudioError.message("Valor fora do intervalo para \(key).")
        }
        return n.doubleValue
    }

    static func edit(_ tool: String, args: [String: Any], model: StudioModel) throws -> [String: Any] {
        switch tool {
        case "profile_request_removal":
            let id = try text(args,"profileID")
            guard id != "default", id != model.selectedProfileID,
                  model.profiles.contains(where: { $0.id == id }) else {
                throw StudioError.message("Escolha um perfil adicional inativo.")
            }
            model.requestedProfileRemoval = id
            model.showingProfiles = true
            return ["requestedProfileID":id,"requiresLocalConfirmation":true]
        case "profile_create", "profile_select", "profile_rename":
            let id: String
            if tool == "profile_create" {
                try model.createProfileForEditing(name: text(args,"name"), copyCurrent: args.flag("copyCurrent"))
                id = model.selectedProfileID
            } else {
                id = try text(args,"profileID")
                if tool == "profile_select" { try model.selectProfileForEditing(id) }
                else { try model.renameProfileForEditing(id, to: text(args,"newName")) }
            }
            guard let profile = model.profiles.first(where: { $0.id == id }) else { throw StudioError.message("Perfil não encontrado.") }
            return ["profileID": id,"name":profile.name,"selectedProfileID":model.selectedProfileID]
        case "studio_redo":
            let before = model.redoCount
            model.redo()
            guard model.redoCount < before else { throw StudioError.message("Não há alterações para refazer.") }
            return ["redone": true]
        case "studio_mode":
            let enabled = args.flag("enabled")
            model.setStudio(enabled)
            guard model.studioMode == enabled else { throw StudioError.message("Não foi possível mudar o modo estúdio.") }
            return ["enabled": enabled]
        case "studio_take":
            guard model.studioMode else { throw StudioError.message("Ative o modo estúdio primeiro.") }
            let fade = args.string("transition") == "fade"
            let duration = fade && args["duration"] != nil ? try checked(args,"duration",1...20000) : 300
            try run(model,"scene.take",["scene":model.sceneName,"transition":args.string("transition"),
                                        "duration":fade ? Int(duration) : 0], undo:false)
            return ["programScene":model.state.string("programScene")]
        case "studio_panel":
            let panel = args.string("panel")
            switch panel {
            case "profiles": model.showingProfiles = true
            case "sources": model.showingAdd = true
            case "chat": model.showingChat = true
            case "guests": model.showingGuests = true
            default: model.outputTab = panel; model.showingOutput = true
            }
            return ["requestedPanel":panel]
        case "canvas_set":
            let w = Int(try checked(args,"width",16...8192)), h = Int(try checked(args,"height",16...8192))
            guard w.isMultiple(of:2), h.isMultiple(of:2) else { throw StudioError.message("Use dimensões pares.") }
            try run(model,"video.configure",args)
            return ["width": model.canvasWidth,"height": model.canvasHeight,"fps":model.state.number("fps")]
        case "scene_duplicate", "scene_delete", "scene_order":
            let scene = try sceneName(args, model:model)
            if tool == "scene_duplicate" {
                let name = try text(args,"name")
                try run(model,"scene.duplicate",["scene":scene,"name":name])
                return ["created":name]
            }
            if tool == "scene_order" {
                let index = try checked(args,"index",0...Double(model.scenes.count-1))
                try run(model,"scene.order",["scene":scene,"index":Int(index)])
                return ["scene":scene,"index":Int(index)]
            }
            try run(model,"scene.delete",["scene":scene])
            model.selectedItem = nil
            return ["removed":scene]
        case "item_lock", "item_remove", "item_layout":
            let scene = try sceneName(args,model:model)
            let id = try itemID(args,scene:scene,model:model)
            let target: [String: Any] = ["scene":scene,"id":id]
            if tool == "item_lock" {
                try run(model,"item.locked",["scene":scene,"id":id,"value":args.flag("locked")])
            } else if tool == "item_remove" {
                guard let item = model.scenes.first(where: { $0.string("name") == scene })?.array("items").first(where: { $0.sceneItemID == id }),
                      !item.flag("locked"), !model.guests.managedSourceNames.contains(item.string("name")) else {
                    throw StudioError.message("Desbloqueie o item antes de removê-lo.")
                }
                try run(model,"source.remove",target)
                if model.sceneName == scene && model.selectedItem == id { model.selectedItem = nil }
            } else {
                try run(model,"item." + args.string("mode"),target)
            }
            return target
        case "source_rename", "camera_mask", "audio_set", "filter_add", "filter_update", "filter_remove":
            return try editSource(tool, args:args, model:model)
        default: throw StudioError.message("Ferramenta MCP desconhecida.")
        }
    }

    private static func editSource(_ tool: String, args: [String: Any], model: StudioModel) throws -> [String: Any] {
        let name = try text(args,"name")
        let item = try sourceItem(name,in:model)
        var payload: [String: Any] = ["name": name]
        switch tool {
        case "source_rename":
            let newName = try text(args,"newName")
            try run(model,"source.rename",["name":name,"newName":newName])
            return ["name":newName]
        case "camera_mask":
            let shapes = ["none","square","oval","circle","rounded-square","rectangle","rounded"]
            guard item.string("type") == "macos-avcapture", !item.flag("locked"),
                  let shape = shapes.firstIndex(of:args.string("shape")) else {
                throw StudioError.message("Escolha uma câmera desbloqueada.")
            }
            var mask: [String: Any] = ["shape":shape, "aspect":1.0,"roundness":0.2,"zoom":1.0,"panX":0,"panY":0]
            let ranges: [String: ClosedRange<Double>] = ["aspect":0.5...2.4,"zoom":1...4,"roundness":0...1,"panX":(-1)...1,"panY":(-1)...1]
            for (key,range) in ranges where args[key] != nil { mask[key] = try checked(args,key,range) }
            try run(model,"source.cameraMask",["name":name,"settings":mask])
        case "audio_set":
            guard item.flag("audio"), args.count > 1 else { throw StudioError.message("Selecione um canal e informe pelo menos um ajuste de áudio.") }
            if let muted = args["muted"] { payload["muted"] = muted }
            if args["gainDB"] != nil {
                let gain = try checked(args,"gainDB",(-60)...26)
                payload["volume"] = gain <= -60 ? 0 : pow(10,gain/20)
            }
            let ranges: [String: ClosedRange<Double>] = ["tracks":0...63,"monitoring":0...2,"syncMS":(-3600000)...3600000]
            for (key,range) in ranges where args[key] != nil { payload[key] = Int(try checked(args,key,range)) }
            try run(model,"audio.set",payload)
        default:
            let label = try text(args,"filter")
            guard !label.hasPrefix("Dante •"), label != "Formato da câmera • Dante" else {
                throw StudioError.message("Filtro interno. Use audio_set ou camera_mask.")
            }
            payload["filter"] = label
            if args["settings"] != nil { payload["settings"] = try settings(args) }
            if tool == "filter_add" {
                let type = try text(args,"type")
                guard filters(model).contains(where: { $0.string("id") == type }) else { throw StudioError.message("Filtro indisponível.") }
                payload["type"] = type
                try run(model,"filter.add",payload)
            } else {
                guard let entry = item.array("filters").first(where: { $0.string("name") == label }),
                      permittedFilters.contains(entry.string("type")) else { throw StudioError.message("Filtro não editável.") }
                if tool == "filter_update" {
                    if let enabled = args["enabled"] { payload["enabled"] = enabled }
                    guard payload.count > 2 else { throw StudioError.message("Informe enabled ou settings.") }
                    try run(model,"filter.update",payload)
                } else {
                    try run(model,"filter.remove",payload)
                }
            }
        }
        model.inspectorRevision += 1
        return ["updated":name]
    }
}
