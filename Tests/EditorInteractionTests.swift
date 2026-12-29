import AppKit
import SwiftUI
import Darwin

var appVersion: String { "test" }

@main enum EditorInteractionTests {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        checkStudioLayoutAndLiveSteps()
        try await checkStudioGainControl()
        // SwiftUI can finish scheduled rendering after a cacheDisplay call. Keep
        // preview windows alive through the test process to avoid tearing down
        // their view graphs while those jobs still reference them.
        var thumbnailWindows: [NSWindow] = []
        for style in 0..<10 {
            let thumbnail = NSHostingView(rootView: VisualizerStyleThumbnail(
                style: style, primary: style == 0 ? .infinity : 0x48D8E8,
                secondary: style == 6 ? .nan : 0x986BFF
            ).frame(width: 144, height: 54))
            thumbnail.frame = NSRect(x: 0, y: 0, width: 144, height: 54)
            let window = NSWindow(contentRect: NSRect(x: -2000, y: -2000, width: 144, height: 54),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = thumbnail
            window.orderBack(nil)
            try await Task.sleep(for: .milliseconds(30))
            let bitmap = thumbnail.bitmapImageRepForCachingDisplay(in: thumbnail.bounds)!
            thumbnail.cacheDisplay(in: thumbnail.bounds, to: bitmap)
            precondition(bitmap.pixelsWide > 0 && bitmap.pixelsHigh > 0)
            window.orderOut(nil)
            thumbnailWindows.append(window)
        }
        print("PASS: all ten audio visualizer thumbnails render, including waveform endpoints and invalid colors")
        fflush(stdout)
        let queue = PropertyEditQueue()
        var edits: [String] = []
        queue.submit(immediate: false) { edits.append("old") }
        queue.submit(immediate: false) { edits.append("latest") }
        // Wait for the asynchronous debounce result with a bounded deadline. A fixed
        // 400 ms sleep races the task's initial scheduling under build load.
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while edits.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        precondition(edits == ["latest"], "debounced edit must execute once")
        queue.submit(immediate: false) { edits.append("canceled") }; queue.cancel()
        try await Task.sleep(for: .milliseconds(350))
        precondition(edits == ["latest"])
        queue.submit(immediate: false) { edits.append("source-A") }; queue.flush()
        queue.submit(immediate: true) { edits.append("source-B") }
        try await Task.sleep(for: .milliseconds(350))
        precondition(edits == ["latest", "source-A", "source-B"])
        print("PASS: coalesced typing, immediate selections, cancellation and flush exactly once")

        let ids: [Int64] = [3,2,1]
        precondition(SourceOrder.moving(ids, from: [0], to: 3) == [2,1,3])
        precondition(SourceOrder.moving(ids, from: [2], to: 0) == [1,3,2])
        precondition(SourceOrder.moving(ids, from: [0,1], to: 3) == [1,3,2])
        precondition(SourceOrder.moving(ids, from: [1], to: 1) == ids)
        precondition(SourceOrder.moving(ids, from: [4], to: 0) == nil)
        precondition(SourceOrder.moving(ids, from: [0], to: -1) == nil)
        precondition(SourceOrder.moving([1,1], from: [0], to: 1) == nil)

        let directory = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("dante-editor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = StudioModel(projectDirectory: directory)
        guard let engine = dante_engine_create_with_config(CommandLine.arguments[1], 640, 360, 10, directory.path) else { fatalError(copied(dante_engine_last_error(nil))) }
        model.engine = engine; model.restoreProfile(); model.refresh()
        for name in ["A", "B", "C"] {
            precondition(model.command("source.add", ["scene":model.sceneName,"type":"color_source_v3","name":name,"settings":["width":640,"height":360,"color":0xFF112233]]))
        }
        if CommandLine.arguments.count > 2 {
            let target = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try Data(copied(dante_engine_save(engine)).utf8).write(to: target.appendingPathComponent("studio.json"))
        }
        let displayed = model.items.reversed().map(\.sceneItemID)
        let selected = displayed[0]; model.selectedItem = selected
        let history = model.undoCount
        model.moveSources(in: model.sceneName, ids: displayed, from: [0], to: 3)
        precondition(model.items.reversed().map { $0.string("name") } == ["B","A","C"])
        precondition(model.undoCount == history + 1 && model.selectedItem == selected)
        let reordered = model.items.map(\.sceneItemID)
        let saved = copied(dante_engine_save(engine))
        model.undo(); precondition(model.items.reversed().map(\.sceneItemID) == displayed)
        model.redo(); precondition(model.items.map(\.sceneItemID) == reordered)
        model.moveSources(in: "wrong-scene", ids: displayed, from: [0], to: 2)
        model.moveSources(in: model.sceneName, ids: displayed, from: [0], to: 2)
        precondition(model.items.map(\.sceneItemID) == reordered)
        precondition(!model.command("scene.reorderSources", ["scene":model.sceneName,"ids":[reordered[0],reordered[0],reordered[2]]]))
        precondition(!model.command("scene.reorderSources", ["scene":model.sceneName,"ids":[reordered[0]]]))
        precondition(model.items.map(\.sceneItemID) == reordered)
        precondition(dante_engine_load(engine,saved)); model.refresh()
        precondition(model.items.map(\.sceneItemID) == reordered)
        let table = NSTableView(); table.addTableColumn(NSTableColumn(identifier:NSUserInterfaceItemIdentifier("source")))
        let controller = SourceListView.Coordinator(model:model); controller.table = table; controller.update(model)
        if #available(macOS 26, *) {
            for glass in [true, false] {
                controller.update(model, glass: glass)
                let cell = controller.tableView(table, viewFor: nil, row: 0)!
                let buttons = cell.subviews.compactMap { $0 as? NSButton }
                precondition(buttons.count == 2)
                for button in buttons {
                    precondition(button.bezelStyle == (glass ? .glass : .rounded))
                    precondition(button.borderShape == .circle)
                    precondition(button.accessibilityLabel()?.isEmpty == false)
                }
            }
            print("PASS: source eye and lock buttons, native glass and solid alternative with accessible names")
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let writer = controller.tableView(table,pasteboardWriterForRow:0)!
        precondition(board.writeObjects([writer]))
        precondition(!controller.valid(source:NSTableView(),pasteboard:board))
        precondition(controller.valid(source:table,pasteboard:board))
        precondition(!controller.drop(source:table,pasteboard:board,row:99))
        let beforeDrop = model.items.reversed().map(\.sceneItemID)
        precondition(controller.drop(source:table,pasteboard:board,row:3))
        precondition(model.items.reversed().map(\.sceneItemID) == [beforeDrop[1],beforeDrop[2],beforeDrop[0]])
        precondition(!controller.valid(source:table,pasteboard:board))
        controller.update(model)
        let contextMenu = controller.menu(row:1)!
        let contextName = controller.rows[1].string("name")
        contextMenu.performActionForItem(at:0)
        precondition(model.showingProperties && model.selectedName == contextName)
        model.showingProperties = false
        print("PASS: AppKit drag pasteboard, foreign/invalid drop rejection, accepted drop updates engine, consumed token, clicked-row properties action")
        let originalName = "A"
        queue.submit(immediate: false) { precondition(model.command("source.update", ["name":originalName,"settings":["width":321]])) }
        model.selectedItem = model.items.first { $0.string("name") == "B" }!.sceneItemID
        queue.flush()
        precondition(model.properties(name:"A").object("settings").number("width") == 321)
        precondition(model.properties(name:"B").object("settings").number("width") == 640)
        let currentScene=model.sceneName
        precondition(!model.reusableSourceNames.contains(currentScene))
        precondition(model.command("scene.create",["name":"Parent QA"]))
        precondition(model.command("scene.create",["name":"Ancestor QA"]))
        precondition(model.command("source.reuse",["scene":"Parent QA","name":currentScene]))
        precondition(model.command("source.reuse",["scene":"Ancestor QA","name":"Parent QA"]))
        precondition(!model.reusableSourceNames.contains("Parent QA") && !model.reusableSourceNames.contains("Ancestor QA"))
        precondition(model.reusableSourceNames.contains("A"))
        precondition(!model.command("source.reuse",["scene":currentScene,"name":currentScene]))
        precondition(!model.command("source.reuse",["scene":currentScene,"name":"Ancestor QA"]))
        precondition(model.command("scene.delete",["scene":"Ancestor QA"]))
        precondition(model.command("scene.delete",["scene":"Parent QA"]))
        print("PASS: reusable choices exclude current scene and direct/indirect ancestors; engine rejects cycles")
        try await runCanvasGestureTests(model:model)
        try await runLiveSettingsTests(model: model, directory: directory)
        try await runFacebookLiveTests(model, directory: directory)
        try await runGuestSecurityTests(model:model,directory:directory)
        let overview = try AgentTools.execute("studio_overview", arguments: [:], model: model)
        precondition((overview["scenes"] as? [[String: Any]])?.isEmpty == false)
        let mcpScene = "MCP QA"
        _ = try AgentTools.execute("scene_create", arguments: ["name": mcpScene], model: model)
        let added = try AgentTools.execute("source_add", arguments: ["scene": mcpScene, "type": "color_source_v3", "name": "Fundo MCP", "settings": ["width": 320, "height": 180, "color": 0xFF112233]], model: model)
        let mcpID = added["id"] as! Int64
        _ = try AgentTools.execute("item_transform", arguments: ["scene": mcpScene, "id": mcpID, "x": 42, "y": 64], model: model)
        _ = try AgentTools.execute("item_visibility", arguments: ["scene": mcpScene, "id": mcpID, "visible": false], model: model)
        let mcpItems = try AgentTools.execute("scene_items", arguments: ["scene": mcpScene], model: model)["items"] as! [[String: Any]]
        precondition(mcpItems.count == 1 && mcpItems[0].number("x") == 42 && !mcpItems[0].flag("visible"))
        precondition(mcpItems[0]["settings"] == nil && !mcpItems[0].string("sourceUUID").isEmpty)
        let reused = try AgentTools.execute("source_reuse", arguments: ["scene": mcpScene, "name": "A"], model: model)
        precondition((reused["id"] as? Int64 ?? 0) > 0)
        let second = try AgentTools.execute("source_reuse", arguments: ["scene": mcpScene, "name": "A"], model: model)
        precondition(second.sceneItemID != reused.sceneItemID, "source_reuse returned the original item ID")
        _ = try AgentTools.execute("item_transform", arguments: ["scene": mcpScene, "id": second.sceneItemID, "x": 317], model: model)
        let copies = try AgentTools.execute("scene_items", arguments: ["scene": mcpScene], model: model).array("items").filter { $0.string("name") == "A" }
        precondition(copies.count == 2 && copies[0].string("sourceUUID") == copies[1].string("sourceUUID"))
        precondition(copies[0].number("x") != 317 && copies[1].number("x") == 317)
        _ = try AgentTools.execute("item_order", arguments: ["scene": mcpScene, "id": mcpID, "index": 0], model: model)
        let savedState = model.state
        model.state["streaming"] = true
        do {
            _ = try AgentTools.execute("scene_create", arguments: ["name": "Must not exist"], model: model)
            preconditionFailure("MCP must not edit while streaming")
        } catch { precondition(!model.scenes.contains(where: { $0.string("name") == "Must not exist" })) }
        model.state = savedState
        do {
            _ = try AgentTools.execute("stream.start", arguments: [:], model: model)
            preconditionFailure("MCP must not expose stream operations")
        } catch { }
        UserDefaults.standard.set(true, forKey: AgentSocket.enabledKey)
        let agent = AgentSocket(model: model)
        agent.applyPreference()
        precondition(agent.running, agent.problem ?? "MCP socket failed")
        let response = try await Task.detached { () throws -> [String: Any] in
            let fd = try AgentWire.socket()
            defer { Darwin.close(fd) }
            var address = AgentWire.address(try AgentWire.path(directory))
            let connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 }
            }
            precondition(connected)
            try AgentWire.writeLine(JSONSerialization.data(withJSONObject: ["tool": "studio_overview", "arguments": [:] as [String: Any]]), to: fd)
            return try JSONSerialization.jsonObject(with: AgentWire.readLine(fd)) as! [String: Any]
        }.value
        precondition(response["ok"] as? Bool == true)
        agent.stop()
        UserDefaults.standard.removeObject(forKey: AgentSocket.enabledKey)
        print("PASS: MCP allowlist, layout edits, redacted reads, live guard, local socket")
        let previousProfile = model.selectedProfileID
        precondition(previousProfile == "default")
        model.createProfile(name: "Entrevistas")
        let interviewsID = model.selectedProfileID
        precondition(interviewsID != previousProfile && model.profiles.count == 2)
        precondition(!model.scenes.contains(where: { $0.string("name") == mcpScene }))
        precondition(model.command("scene.create", ["name": "Cenário entrevista"]))
        model.selectProfile(previousProfile)
        precondition(model.selectedProfileID == previousProfile && model.scenes.contains(where: { $0.string("name") == mcpScene }))
        precondition(!model.scenes.contains(where: { $0.string("name") == "Cenário entrevista" }))
        model.selectProfile(interviewsID)
        precondition(model.scenes.contains(where: { $0.string("name") == "Cenário entrevista" }))
        model.renameProfile(interviewsID, to: "Conversas")
        precondition(model.selectedProfileName == "Conversas")
        let reopened = try ProductionProfiles(directory: directory)
        precondition(reopened.selectedID == interviewsID && reopened.selected.name == "Conversas")
        precondition(model.undoCount == 0 && model.redoCount == 0)
        try checkAgentEditor(model)
        try checkProfileRecovery(model, directory: directory)
        print("PASS: production profiles isolate scene collections, persist last selection and rename, clear cross-profile history")
        model.shutdown()
        print("PASS: actual engine reorder, one-step undo/redo, stable selection, stale/invalid order rejection, save/load and source-bound edits; no physical devices or public output")
    }
}

@MainActor private func checkStudioGainControl() async throws {
    final class Value { var gain = -12.0 }
    let value = Value()
    let binding = Binding<Double>(get: { value.gain }, set: { value.gain = $0 })
    let root = VerticalGainSlider(value: binding, name: "Canal de teste")
        .frame(width: 32).studioSlider(vertical: true).frame(height: 158)
    let host = NSHostingView(rootView: root)
    let window = NSWindow(contentRect: NSRect(x: -2000, y: -2000, width: 44, height: 158),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    func fader(in view: NSView) -> NSSlider? {
        if let slider = view as? NSSlider { return slider }
        for child in view.subviews {
            if let slider = fader(in: child) { return slider }
        }
        return nil
    }
    let timeout = ContinuousClock.now.advanced(by: .seconds(2))
    while fader(in: host) == nil && ContinuousClock.now < timeout {
        try await Task.sleep(for: .milliseconds(20))
    }
    guard let slider = fader(in: host) else { preconditionFailure("Missing AppKit volume slider") }
    precondition(slider.isVertical && slider.isContinuous && slider.isEnabled)
    precondition(slider.minValue == -60 && slider.maxValue == AudioBoostScale.maximumDecibels)
    precondition(slider.doubleValue == -12 && slider.accessibilityLabel() == "Volume de Canal de teste")
    for target in [-60.0, -18.5, 0.0, AudioBoostScale.maximumDecibels] {
        slider.doubleValue = target
        precondition(slider.sendAction(slider.action, to: slider.target))
        precondition(abs(value.gain - target) < 0.0001)
    }
    print("PASS: native vertical fader, accessibility name, continuous gain, silence, unity and maximum boost")
}

@MainActor private func checkStudioLayoutAndLiveSteps() {
    let compact = StudioLayout(size: StudioLayout.minimum)
    precondition(compact.compact && compact.short && !compact.showPartner)
    precondition(!compact.shows(.scenes, preferred: true, selection: nil))
    precondition(compact.shows(.scenes, preferred: false, selection: .scenes))
    precondition(!compact.shows(.properties, preferred: true, selection: .scenes))
    let wide = StudioLayout(size: CGSize(width: 1550, height: 850))
    precondition(wide.showPartner && wide.shows(.properties, preferred: true, selection: .scenes))
    precondition(!wide.shows(.scenes, preferred: false, selection: .scenes))
    for width in stride(from: 720, through: 1600, by: 10) {
        let layout = StudioLayout(size: CGSize(width: width, height: 480))
        for (left, right) in [(true, false), (false, true), (false, false), (!layout.compact, !layout.compact)] {
            let rails = StudioRails(layout: layout, left: left, right: right, sceneWidth: 320, propertyWidth: 420)
            precondition(rails.sceneRange.contains(rails.scenes) && rails.propertyRange.contains(rails.properties))
            precondition(CGFloat(width) - rails.scenes - rails.properties - 2 * StudioRails.divider >= 412)
        }
    }
    let sizing = OutputSettingsView.panelSize
    precondition(sizing.initial(in: .zero) == sizing.minimum)
    precondition(sizing.initial(in: CGSize(width: 1600, height: 1000)) == sizing.ideal)
    for space in stride(from: CGFloat(0), through: 900, by: 5) {
        let range = CanvasPanelLayout.limits(available: space)
        precondition(range.lowerBound >= 0 && range.upperBound <= space)
        precondition(range.contains(CanvasPanelLayout.height(fraction: .nan, available: space)))
        if space >= 330 { precondition(space - range.upperBound >= 168) }
    }

    var state = YouTubeDraftState()
    state.createdBroadcast = "sample"
    var event = YouTubeBroadcast(["id": "sample", "status": ["lifeCycleStatus": "ready"],
                                  "snippet": ["scheduledStartTime": "2026-12-01T12:00:00Z"]])
    precondition(LivePreparationStep(state: state, event: nil) == .finish)
    state.selectedBroadcast = event.id
    precondition(LivePreparationStep(state: state, event: nil) == .missing)
    precondition(LivePreparationStep(state: state, event: event, now: .distantFuture) == .past)
    precondition(LivePreparationStep(state: state, event: event, now: .distantPast) == .review)
    for (status, step) in [("complete", LivePreparationStep.ended), ("revoked", .unavailable),
                           ("live", .running), ("liveStarting", .running), ("unknown", .missing)] {
        event.lifeCycle = status
        precondition(LivePreparationStep(state: state, event: event) == step)
    }
    state.creationUncertain = true
    precondition(LivePreparationStep(state: state, event: nil) == .verify)
    print("PASS: compact and desktop layouts, mixer bounds, panel sizing and YouTube preparation states")
}

private extension EditorInteractionTests {
    @MainActor static func checkProfileRecovery(_ model: StudioModel, directory: URL) throws {
        let original = model.selectedProfileID
        try model.createProfileForEditing(name: "Recuperação", copyCurrent: false)
        let target = model.selectedProfileID
        precondition(model.command("scene.create", ["name": "Cena recuperável"]))
        try model.selectProfileForEditing(original)
        let index = try ProductionProfiles(directory: directory)
        let store = try ProjectStore(directory: index.directory(for: target)!)
        let valid = try Data(contentsOf: store.current)
        let rejected = Data(#"{"sources":[]}"#.utf8)
        try rejected.write(to: store.current, options: .atomic)
        try rejected.write(to: store.backup, options: .atomic)
        do {
            try model.selectProfileForEditing(target)
            preconditionFailure("Two invalid projects must not change the active profile")
        } catch { precondition(model.selectedProfileID == original) }
        try valid.write(to: store.backup, options: .atomic)
        _ = try AgentTools.execute("profile_select", arguments: ["profileID": target], model: model)
        precondition(model.selectedProfileID == target && model.scenes.contains { $0.entryName == "Cena recuperável" })
        let files = try FileManager.default.contentsOfDirectory(at: store.directory, includingPropertiesForKeys: nil)
        let preserved = try files.filter { $0.lastPathComponent.hasPrefix("studio.rejected-") }.map { try Data(contentsOf: $0) }
        precondition(preserved == [rejected])
        try model.selectProfileForEditing(original)
        let backup = try Data(contentsOf: store.backup)
        precondition(backup == valid)
        print("PASS: profile switch recovers an engine-rejected project and preserves both files")
    }

    @MainActor static func checkAgentEditor(_ model: StudioModel) throws {
        @discardableResult func call(_ tool: String, _ args: [String:Any] = [:]) throws -> [String:Any] {
            try AgentTools.execute(tool, arguments: args, model: model)
        }
        func reject(_ tool: String, _ args: [String:Any]) {
            do { try call(tool,args); preconditionFailure("Unexpected success: \(tool)") } catch {}
        }
        let initial = model.selectedProfileID
        let scene = model.sceneName
        let profile = try call("profile_create", ["name":"Natal QA","copyCurrent":true])
        let id = profile.string("profileID")
        precondition(!id.isEmpty && id != initial && model.sceneName == scene)
        reject("profile_select",["profileID":"not-a-profile"])
        reject("profile_create",["name":"Natal QA"])
        try call("profile_rename",["profileID":id,"newName":"Natal separado"])
        let listing = try call("profile_list")
        precondition(listing.array("profiles").contains { $0.string("name") == "Natal separado" })
        reject("profile_request_removal",["profileID":"default"])
        reject("profile_request_removal",["profileID":id])
        let new = "Cópia MCP"
        try call("scene_duplicate",["scene":scene,"name":new])
        try call("scene_order",["scene":new,"index":0])
        precondition(model.scenes.first?.string("name") == new)
        try call("studio_mode",["enabled":true])
        let program = model.state.string("programScene")
        try call("scene_select",["scene":new])
        precondition(model.studioMode && model.sceneName == new && model.state.string("programScene") == program)
        try call("studio_take",["transition":"cut"])
        precondition(model.state.string("programScene") == new)
        try call("studio_mode",["enabled":false])
        let dis = try call("display_list")
        precondition(dis.array("displays").allSatisfy { !$0.string("display_uuid").isEmpty && $0["title"] == nil })
        let display = ["display_uuid":"unit-display"]
        let capture = try AgentTools.monitorSettings(display,available:[display],authorized:true,creating:true)
        precondition(capture.flag("hide_obs") && capture.flag("show_cursor") && capture.string("display_uuid") == "unit-display")
        do {
            _ = try AgentTools.monitorSettings(display,available:[display],authorized:false,creating:true)
            preconditionFailure("Missing screen permission must block monitor creation")
        } catch {}
        let screen = try call("source_options",["type":"screen_capture"])
        precondition(screen["displays"] != nil && screen["window"] == nil)
        for bad: [String:Any] in [[:],["display_uuid":"unknown"],["type":1,"window":1],["application":"other"]] {
            reject("source_add",["scene":new,"name":"Denied","type":"screen_capture","settings":bad])
        }
        let qr: [String:Any] = ["qrType":"url","qrValue":"https://academy.dantetesta.com.br/"]
        let code = try call("source_add",["scene":new,"type":"dante_qrcode","name":"QR de teste","settings":qr])
        let qid = code.sceneItemID
        let target: [String:Any] = ["scene":new,"id":qid]
        precondition(qid > 0)
        let rendered = model.properties(name:"QR de teste").object("settings")
        precondition(!rendered.string("imagePNG").isEmpty && rendered.string("qrPayload")==qr.string("qrValue"))
        try call("source_update",["name":"QR de teste","settings":["qrValue":"https://example.org"]])
        precondition(model.properties(name:"QR de teste").object("settings").string("qrPayload")=="https://example.org")
        try call("source_rename",["name":"QR de teste","newName":"Meu QR"])
        reject("source_update",["name":"Meu QR","settings":["imagePNG":"invalid"]])
        reject("item_order",["scene":new,"id":qid,"index":true])
        reject("item_layout",["scene":new,"id":qid,"mode":"remove"])
        try call("item_layout",["scene":new,"id":qid,"mode":"center"])
        try call("item_lock",["scene":new,"id":qid,"locked":true])
        reject("item_remove",["scene":new,"id":qid,"confirm":true])
        try call("item_lock",["scene":new,"id":qid,"locked":false])
        let safe = try call("scene_items",["scene":new])
        precondition(!jsonString(safe).contains("imagePNG") && !jsonString(safe).contains("example.org"))
        let types = try call("filter_types").array("filters")
        guard let filter = types.first(where: { $0.string("id") == "crop_filter" }) else {
            preconditionFailure("Missing native crop filter")
        }
        try call("filter_add",["name":"Meu QR","filter":"Recorte QA","type":filter.string("id"),"settings":["left":1]])
        try call("filter_update",["name":"Meu QR","filter":"Recorte QA","enabled":false])
        reject("filter_remove",["name":"Meu QR","filter":"Recorte QA","confirm":false])
        try call("filter_remove",["name":"Meu QR","filter":"Recorte QA","confirm":true])
        reject("audio_set",["name":"Meu QR","muted":true])
        reject("camera_mask",["name":"Meu QR","shape":"circle"])
        let audio = try call("source_add",["scene":new,"name":"Aba QA local","type":"dante_browser_tab_audio","settings":[:]])
        precondition(audio.sceneItemID > 0)
        try call("audio_set",["name":"Aba QA local","muted":true,"gainDB":-6,"syncMS":24])
        let first = try call("scene_items",["scene":new,"limit":1])
        precondition(first.array("items").count == 1 && first.number("nextOffset") == 1)
        reject("scene_items",["scene":new,"limit":0])
        let channels = try call("scene_items",["scene":new]).array("items")
        precondition(channels.contains { $0.string("name") == "Aba QA local" && $0.flag("muted") && $0.number("syncMS") == 24 })
        reject("audio_set",["name":"Aba QA local","tracks":64])
        reject("item_remove",target)
        try call("item_remove",["scene":new,"id":qid,"confirm":true])
        try call("studio_undo")
        try call("studio_redo")
        reject("scene_delete",["scene":new,"confirm":false])
        try call("scene_delete",["scene":new,"confirm":true])
        reject("canvas_set",["width":721,"height":480,"fps":30])
        try call("profile_select",["profileID":initial])
        precondition(model.selectedProfileID == initial && model.sceneName == scene)
        let empty = try call("profile_create",["name":"Em branco"])
        precondition(model.items.isEmpty && empty.string("profileID") != initial)
        try call("profile_select",["profileID":initial])
        let mutation = ["name":"Nunca criar"]
        model.pendingLive = LiveLaunch(channel:"QA",title:"QA",server:"",key:"")
        reject("scene_create",mutation)
        model.pendingLive = nil
        model.countdown.start(interval:.seconds(60)) { preconditionFailure("unexpected countdown completion") }
        reject("profile_create",mutation)
        reject("scene_create",mutation)
        model.countdown.cancel()
        model.preparingLive = true
        reject("scene_create",mutation)
        model.preparingLive = false
        model.updateInstalling = true
        reject("scene_create",mutation)
        model.updateInstalling = false
        print("PASS: MCP profiles, displays, screen rejection, scene editing, studio mode, QR rendering, mixer, filters, redaction and countdown locks")
    }
}
