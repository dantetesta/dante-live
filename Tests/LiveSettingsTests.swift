import Foundation

@MainActor private func checkOutputStatus(_ model: StudioModel) {
    let initial = model.state
    let oldNotice = model.notice
    let oldError = model.error
    defer {
        model.state = initial
        model.updateOutputStatus()
        model.notice = oldNotice
        model.error = oldError
    }
    for (code, expected) in [(-8, "codificação"), (-7, "disco"), (-5, "conexão")] {
        model.state["outputs"] = ["stream": ["code": code, "error": ""]]
        model.updateOutputStatus()
        let message = model.error ?? ""
        precondition(message.contains(String(code)) && message.contains(expected), "Incorrect output message for \(code): \(message)")
        precondition(code == -7 || !message.contains("disco"))
        model.error = nil
        model.updateOutputStatus()
        precondition(model.error == nil, "A single failure must not reopen the same alert")
    }
    for flag in ["starting", "started", "active", "reconnecting", "stopping", "busy"] {
        model.state["outputs"] = ["stream": [flag: true]]
        precondition(model.streaming && model.active && model.updateCheckBlocked && !model.canSwitchProfile,
                     "Unprotected stream phase: \(flag)")
    }
    model.state["outputs"] = ["stream": ["started": true, "active": true]]
    model.updateOutputStatus()
    let started = model.notice
    model.state["outputs"] = ["stream": ["reconnecting": true]]
    model.updateOutputStatus()
    precondition(model.notice == started && model.streamStatus == "RECONECTANDO")
    model.state["outputs"] = ["stream": ["reconnecting": true, "stopping": true]]
    precondition(model.streamStatus == "FINALIZANDO")
    model.state["outputs"] = ["stream": ["busy": true]]
    precondition(model.streamStatus == "FINALIZANDO")
    model.state["outputs"] = ["stream": [:] as [String: Any]]
    model.updateOutputStatus()
    precondition(!model.active && model.notice == "Transmissão encerrada" && model.streamStatus == "PARADA")
    for flag in ["starting", "started", "active", "reconnecting", "stopping", "busy"] {
        model.state["outputs"] = ["facebook": [flag: true]]
        precondition(model.facebookStreaming && !model.primaryStreaming && model.active && model.updateCheckBlocked)
        precondition(!model.canSwitchProfile && model.liveOperationInProgress)
    }
    model.state["outputs"] = ["facebook": ["started": true], "stream": ["code": -5]]
    model.updateOutputStatus()
    precondition(model.sendingVideo && model.error?.contains("outro destino") == true)
    let overview = try! AgentTools.execute("studio_overview", arguments: [:], model: model)
    precondition(overview.flag("live") && !overview.flag("canEdit") && overview["outputs"] == nil)
    precondition((try? AgentTools.execute("scene_create", arguments: ["name": "blocked"], model: model)) == nil)
    var room = GuestRoomStreamLifecycle()
    precondition(!room.ended(["started": true], facebook: ["started": true]))
    precondition(!room.ended([:], facebook: ["reconnecting": true]))
    precondition(!room.ended([:], facebook: ["stopping": true]))
    precondition(room.ended([:], facebook: [:]))
    precondition(!room.ended([:], facebook: [:]))
    precondition(!room.ended([:], facebook: ["started": true]))
    precondition(room.ended([:]))
    print("PASS: Facebook phases protect guests, profiles, updates and remaining destination")
    print("PASS: output diagnostics, duplicate alert suppression and stream lifecycle guards")
}

@MainActor func runLiveSettingsTests(model: StudioModel, directory: URL) async throws {
    checkOutputStatus(model)
    func verify(_ condition: @autoclosure () throws -> Bool) throws { let result = try condition(); precondition(result) }
    try verify(AudioBoostScale.position(for: 1) == AudioBoostScale.normalPosition)
    try verify(abs(AudioBoostScale.volume(for: AudioBoostScale.position(for: 2.5)) - 2.5) < 0.0001)
    try verify(AudioBoostScale.volume(for: 1) == AudioBoostScale.maximumVolume)
    let savedEngine = copied(dante_engine_save(model.engine))
    model.catalog = jsonObject(copied(dante_engine_catalog(model.engine)))
    model.outputConfiguration.encoder = model.catalog.string("defaultEncoder")
    let store = LiveSettingsStore(url: directory.appendingPathComponent("settings-test.json"))
    var secrets: [String: String] = [:]
    let vault = LiveKeyVault(read: { secrets[$0] ?? "" }, save: { secrets[$1] = $0 }, delete: { secrets[$0] = nil })
    let settings = LiveSettingsModel(model: model, store: store, vault: vault)
    settings.edit({ $0.server = "rtmp://127.0.0.1:1935/test" }, immediate: true)
    settings.editKey("fixture-private-key")
    settings.editVideo(\.bitrate, 8500); settings.editVideo(\.bitrate, 9200)
    settings.flush()
    try verify(try store.load()!.video.bitrate == 9200)
    settings.editManualDraft(\.title, "Entrevista de teste")
    settings.editManualDraft(\.description, "Descrição local para conferir no destino RTMP.")
    try verify(settings.saveManualDraft())
    try verify(try store.load()!.manualLive?.title == "Entrevista de teste")
    try verify(secrets[settings.document.keyAccount] == "fixture-private-key")
    let serialized = try String(contentsOf: store.url, encoding: .utf8)
    try verify(!serialized.contains("fixture-private-key"))
    let reopened = LiveSettingsModel(model: model, store: store, vault: vault)
    reopened.loadKey()
    try verify(reopened.document.server == "rtmp://127.0.0.1:1935/test" && reopened.key == "fixture-private-key")
    try verify(reopened.video.bitrate == 9200)
    try verify(reopened.manualDraft.title == "Entrevista de teste")
    reopened.edit({ $0.youtubeMode = true }, immediate: true)
    try verify(reopened.manualDraft.title == "Entrevista de teste")
    reopened.edit({ $0.youtubeMode = false }, immediate: true)
    try verify(reopened.manualDraft.title == "Entrevista de teste")
    try verify(reopened.savePreset(name: "Minha live"))
    let custom = reopened.document.presets[0]
    try verify(!reopened.savePreset(name: "MINHA LIVE"))
    let channelStore = LiveSettingsStore(url: directory.appendingPathComponent("channels.json"))
    var channelSecrets: [String:String] = [:]; var rejectedAccount = ""
    let channelVault = LiveKeyVault(read: { if $0 == rejectedAccount { throw StudioError.message("Denied fixture") }; return channelSecrets[$0] ?? "" }, save: { channelSecrets[$1] = $0 }, delete: { channelSecrets[$0] = nil })
    let channels = LiveSettingsModel(model: model, store: channelStore, vault: channelVault)
    channels.edit({ $0.server = "rtmps://example.test/live" }, immediate: true); channels.editKey("key-one"); channels.flush()
    try verify(channels.saveChannel(name: "Canal um")); let one = channels.selectedChannel!
    channels.selectChannel(nil)
    channels.edit({ $0.server = "rtmps://example.test/live" }, immediate: true); channels.editKey("key-two"); channels.flush()
    try verify(channels.saveChannel(name: "Canal dois")); let two = channels.selectedChannel!
    try verify(one.keyAccount != two.keyAccount)
    channels.selectChannel(one.id); try verify(channels.key == "key-one")
    channels.editKey("key-one-updated"); channels.flush()
    rejectedAccount = two.keyAccount; channels.selectChannel(two.id)
    try verify(channels.document.selectedChannelID == one.id && channels.key == "key-one-updated")
    rejectedAccount = ""; channels.selectChannel(two.id); try verify(channels.key == "key-two")
    channels.renameChannel(two.id, name: "Segundo canal")
    let channelReload = LiveSettingsModel(model: model, store: channelStore, vault: channelVault); channelReload.loadKey()
    try verify(channelReload.selectedChannel?.name == "Segundo canal" && channelReload.key == "key-two")
    channels.deleteChannel(one.id); try verify(channelSecrets[one.keyAccount] == nil && channelSecrets[two.keyAccount] == "key-two")
    let channelJSON = try String(contentsOf: channelStore.url, encoding: .utf8)
    try verify(!channelJSON.contains("key-one") && !channelJSON.contains("key-two"))
    var legacy = jsonObject(channelJSON); legacy["channels"] = nil; legacy["selectedChannelID"] = nil; legacy["youtubeMode"] = nil; legacy["manualLive"] = nil
    let migrated = try JSONDecoder().decode(LiveSettingsDocument.self, from: Data(jsonString(legacy).utf8))
    try verify(migrated.channels == nil && migrated.youtubeMode == nil && migrated.manualLive == nil)
    try verify(migrated.facebook == nil && migrated.facebookMode == nil && migrated.destinationCount == 1)
    for choice in LiveDestinationChoice.allCases {
        channels.selectDestinations(youtube: choice.usesYouTube, facebook: choice.facebookMode)
        try verify(LiveDestinationChoice(try channelStore.load()!) == choice)
        try verify(channels.document.destinationCount == (choice.facebookMode == .additional ? 2 : 1))
    }
    try verify((try? channels.facebookConnection()) == nil)
    channels.editFacebookKey("key-two")
    try verify((try? channels.facebookConnection()) == nil)
    channels.editFacebookKey("fb-session-only")
    channels.flush()
    let fbAccount = channels.document.facebook!.keyAccount
    try verify(channelSecrets[fbAccount] == nil)
    try verify(try channels.facebookConnection()?.key == "fb-session-only")
    channels.rememberFacebookKey(true)
    try verify(channelSecrets[fbAccount] == "fb-session-only" && channelSecrets[two.keyAccount] == "key-two")
    let stored = try String(contentsOf: channelStore.url, encoding: .utf8)
    try verify(!stored.contains("fb-session-only") && !stored.contains("key-two"))
    let restored = LiveSettingsModel(model: model, store: channelStore, vault: channelVault)
    restored.loadKey()
    try verify(try restored.facebookConnection()?.key == "fb-session-only" && restored.key == "key-two")
    for server in ["rtmp://live-api-s.facebook.com/rtmp/", "rtmps://facebook.com.example.test/rtmp/",
                   "rtmps://live-api-s.facebook.com/rtmp/secret", "rtmps://live-api-s.facebook.com/rtmp/?key=secret",
                   "rtmps://user@live-api-s.facebook.com/rtmp/"] {
        restored.editFacebookServer(server); restored.flush()
        try verify(restored.problem != nil && (try? restored.facebookConnection()) == nil)
        try verify(try channelStore.load()?.facebook?.server == FacebookSettings.defaultServer)
    }
    restored.editFacebookServer(FacebookSettings.defaultServer)
    restored.rememberFacebookKey(false)
    try verify(channelSecrets[fbAccount] == nil && channelSecrets[two.keyAccount] == "key-two")
    let original = model.liveSettings
    model.liveSettings = restored
    restored.selectDestinations(youtube: false, facebook: .only)
    model.beginLive()
    guard let single = model.pendingLive else { preconditionFailure("Missing Facebook confirmation") }
    let args = single.streamArguments(video: restored.video)
    try verify(single.facebookOnly && args["server"] == nil && args["key"] == nil && args["facebook"] != nil)
    restored.editFacebookKey("new-key")
    model.confirmLive(single)
    try verify(!model.active && model.countdown.remaining == nil && model.error?.contains("mudaram") == true)
    model.error = nil
    restored.selectDestinations(youtube: false, facebook: .additional)
    model.beginLive()
    guard let pair = model.pendingLive else { preconditionFailure("Missing two-target confirmation") }
    let both = pair.streamArguments(video: restored.video)
    try verify(pair.destinationCount == 2 && both["key"] as? String == "key-two")
    try verify((both["facebook"] as? [String:String])?["key"] == "new-key")
    model.pendingLive = nil
    model.liveSettings = original
    let singleFit = ConnectionDiagnosis(uploadMbps: 12, fps: 30, videoBitrate: 6000, audioBitrate: 128)
    let dualFit = ConnectionDiagnosis(uploadMbps: 12, fps: 30, videoBitrate: 6000, audioBitrate: 128, destinations: 2)
    try verify(singleFit.currentFits && !dualFit.currentFits)
    print("PASS: destination choices, Facebook-only and dual plan, credential isolation, confirmation, upload budget")
    try verify(channels.suggestedPresetName == "Preset personalizado 1")
    try verify(channels.savePreset(name: channels.suggestedPresetName)); try verify(channels.suggestedPresetName == "Preset personalizado 2")
    channels.renamePreset(channels.selectedPreset!.id, name: "Minha qualidade")
    try verify(channels.selectedPreset?.name == "Minha qualidade")
    print("PASS: named channels on same server keep independent keys, denied key access preserves selection, rename/reopen/delete isolation, no plaintext keys, legacy migration, automatic preset names")
    // Simulate an active transmission: configuration must persist without resetting video.
    let width = model.canvasWidth
    model.state["streaming"] = true
    reopened.choose(LiveQuality.qhd.rawValue)
    try verify(model.canvasWidth == width && reopened.video.width == 2560)
    try verify(try store.load()!.video.width == 2560)
    reopened.choose(custom.id.uuidString)
    try verify(reopened.video == custom.video)
    reopened.setUpload(2, immediate: true)
    try verify(reopened.video == custom.video) // custom bitrate is not overwritten by a speed test.
    reopened.editVideo(\.bitrate, 9300); reopened.flush()
    try verify(reopened.document.selection == "custom" && reopened.document.presets[0].video == custom.video)
    reopened.rememberKey(false)
    try verify(secrets.isEmpty)
    let noKey = LiveSettingsModel(model: model, store: store, vault: vault); noKey.loadKey()
    try verify(noKey.key.isEmpty)
    let beforeInvalid = try Data(contentsOf: store.url)
    reopened.editVideo(\.width, 13); reopened.flush()
    try verify(reopened.problem != nil && (try Data(contentsOf: store.url)) == beforeInvalid)
    reopened.choose(custom.id.uuidString)
    reopened.removePreset(custom.id)
    try verify(reopened.document.presets.isEmpty)
    let badURL = directory.appendingPathComponent("broken-settings.json")
    try Data("broken".utf8).write(to: badURL)
    let broken = LiveSettingsModel(model: model, store: LiveSettingsStore(url: badURL), vault: vault)
    broken.editVideo(\.bitrate, 20000, immediate: true)
    try verify(try String(contentsOf: badURL, encoding: .utf8) == "broken")
    model.state["streaming"] = false
    model.refresh()
    // Apply desired video on the real engine, still without starting a network output.
    reopened.editKey("fixture-private-key"); reopened.flush()
    try verify(reopened.prepareStream())
    try verify(Int(model.canvasWidth) == reopened.video.width)
    try verify(!model.command("recording.start", ["path":"/tmp/not-created.mkv"]))
    try verify(!model.command("replay.start"))
    try verify(dante_engine_load(model.engine, savedEngine)); model.refresh()
    print("PASS: autosave/reopen, isolated vault, no plaintext key, preset creation/selection/duplicate rejection/deletion, custom preservation, active-output deferral, invalid/corrupt file preservation, real video apply, recording/replay rejected")

    // Exercise the real libobs audio callback with synthetic PCM, not a physical microphone.
    var wav = Data()
    func ascii(_ value: String) { wav.append(contentsOf: value.utf8) }
    func le<T: FixedWidthInteger>(_ value: T) { var value = value.littleEndian; withUnsafeBytes(of: &value) { wav.append(contentsOf: $0) } }
    ascii("RIFF"); le(UInt32(36 + 192000)); ascii("WAVEfmt "); le(UInt32(16)); le(UInt16(1)); le(UInt16(2)); le(UInt32(48000)); le(UInt32(192000)); le(UInt16(4)); le(UInt16(16)); ascii("data"); le(UInt32(192000))
    for frame in 0..<48000 { let sample = Int16(sin(Double(frame) * 2 * Double.pi * 440 / 48000) * 10000); le(sample); le(sample/4) }
    let tone = directory.appendingPathComponent("signal.wav"); try wav.write(to: tone)
    try verify(model.command("source.add", ["type":"ffmpeg_source", "name":"Signal fixture", "settings":["local_file":tone.path,"is_local_file":true,"looping":true]]))
    try verify(model.command("audio.set", ["name":"Signal fixture", "monitoring":0]))
    var observed = false
    for _ in 0..<20 {
        try await Task.sleep(for: .milliseconds(100)); model.refresh()
        let source = model.items.first { $0.string("name") == "Signal fixture" }!
        if source.number("signalAge", -1) >= 0 && source.number("signalAge") < 1 { observed = true; break }
    }
    try verify(observed)
    let meter = jsonObject(copied(dante_engine_audio_levels(model.engine))).object("Signal fixture")
    let peaks = meter["peak"] as! [Double], rms = meter["rms"] as! [Double], hold = meter["hold"] as! [Double]
    try verify(peaks.count == 2 && peaks[0] > -20 && peaks[0]-peaks[1] > 10 && peaks[0]-peaks[1] < 14)
    try verify(rms[0] < peaks[0] && hold[0] >= peaks[0]-0.1)
    try verify(model.command("audio.set",["name":"Signal fixture","volume":2.5]))
    model.refresh()
    let boosted=model.items.first { $0.string("name") == "Signal fixture" }!
    try verify(abs(boosted.number("volume")-2.5)<0.02)
    try verify(boosted.array("filters").contains { $0.string("type")=="gain_filter" && $0.string("name")=="Dante • Reforço de volume" })
    try verify(boosted.array("filters").contains { $0.string("type")=="limiter_filter" && $0.string("name")=="Dante • Proteção de pico" })
    let boostFilters=boosted.array("filters")
    try verify(boostFilters.firstIndex(where:{ $0.string("type")=="gain_filter" })! < boostFilters.firstIndex(where:{ $0.string("type")=="limiter_filter" })!)
    var boostedPeak = -96.0
    for _ in 0..<15 {
        try await Task.sleep(for: .milliseconds(100))
        let boostedMeter = jsonObject(copied(dante_engine_audio_levels(model.engine))).object("Signal fixture")
        boostedPeak = (boostedMeter["peak"] as? [Double])?.first ?? -96
        if boostedPeak > peaks[0] + 5 { break }
    }
    try verify(boostedPeak > peaks[0] + 5 && boostedPeak <= 0)
    try verify(model.command("audio.set",["name":"Signal fixture","volume":1]))
    model.refresh()
    let normal=model.items.first { $0.string("name") == "Signal fixture" }!
    try verify(abs(normal.number("volume")-1)<0.001 && !normal.array("filters").contains { $0.string("name")=="Dante • Reforço de volume" || $0.string("name")=="Dante • Proteção de pico" })
    try verify(model.command("audio.set",["name":"Signal fixture","muted":true]))
    try verify((jsonObject(copied(dante_engine_audio_levels(model.engine))).object("Signal fixture")["peak"] as! [Double]).allSatisfy { $0 == -96 })
    try verify(model.command("audio.set",["name":"Signal fixture","muted":false]))
    try verify(model.command("media.stop", ["name":"Signal fixture"]))
    try await Task.sleep(for: .milliseconds(1300)); model.refresh()
    try verify(model.items.first { $0.string("name") == "Signal fixture" }!.number("signalAge") > 0.5)
    try verify((jsonObject(copied(dante_engine_audio_levels(model.engine))).object("Signal fixture")["peak"] as! [Double]).allSatisfy { $0 == -96 })
    try verify(model.command("audio.set",["name":"Signal fixture","volume":2.5]))
    let boostedEngine=copied(dante_engine_save(model.engine))
    guard dante_engine_load(model.engine,boostedEngine) else { throw StudioError.message("Boost QA: projeto não reabriu.") }
    model.refresh()
    guard let restoredBoost=model.items.first(where:{ $0.string("name") == "Signal fixture" }) else { throw StudioError.message("Boost QA: fonte não voltou.") }
    guard abs(restoredBoost.number("volume")-2.5)<0.02 else { throw StudioError.message("Boost QA: volume não persistiu.") }
    guard restoredBoost.array("filters").contains(where:{ $0.string("type")=="limiter_filter" }) else { throw StudioError.message("Boost QA: limitador não persistiu.") }
    let restoredFilters=restoredBoost.array("filters")
    guard let gainIndex=restoredFilters.firstIndex(where:{ $0.string("type")=="gain_filter" }),let limiterIndex=restoredFilters.firstIndex(where:{ $0.string("type")=="limiter_filter" }),gainIndex<limiterIndex else { throw StudioError.message("Boost QA: ordem dos filtros incorreta.") }
    try verify(dante_engine_load(model.engine, savedEngine)); model.refresh()
    print("PASS: real libobs synthetic PCM updates signal timestamp; stopped media ages out without stale-level false recovery")
    print("PASS: stereo peak/RMS/hold from real PCM, independent channel levels, mute and stopped-source meters clear")

    var watch = MicrophoneSilenceWatch()
    let unpluggedLapel: [String: Any] = ["sourceUUID": "lapel", "name": "Lapela", "sourceActive": false]
    try verify(microphoneOnAir(unpluggedLapel, programAudioIDs: ["lapel"]))
    try verify(!microphoneOnAir(unpluggedLapel, programAudioIDs: []))
    func mic(_ age: Double?, enabled: Bool = true) -> [MicrophoneSample] { [MicrophoneSample(id: "mic", name: "Microfone", enabled: enabled, signalAge: age)] }
    try verify(watch.update(mic(nil), live: true, now: 0).isEmpty)
    try verify(watch.update(mic(nil), live: true, now: 29.9).isEmpty)
    try verify(watch.update(mic(nil), live: true, now: 30) == ["Microfone"])
    watch.acknowledgeCurrent()
    try verify(watch.update(mic(nil), live: true, now: 90).isEmpty)
    try verify(watch.update(mic(0), live: true, now: 90.1).isEmpty)
    try verify(watch.update(mic(30), live: true, now: 120.1) == ["Microfone"])
    watch.acknowledgeCurrent()
    try verify(watch.update(mic(nil, enabled: false), live: true, now: 121).isEmpty)
    try verify(watch.update(mic(nil), live: true, now: 122).isEmpty)
    try verify(watch.update(mic(nil), live: true, now: 152) == ["Microfone"])
    watch.acknowledgeCurrent()
    try verify(watch.update(mic(nil), live: false, now: 200).isEmpty)
    try verify(watch.update(mic(nil), live: true, now: 201).isEmpty)
    try verify(watch.update([], live: true, now: 250).isEmpty)
    print("PASS: microphone 30-second threshold, dismiss until recovery, renewed silence, intentional mute/inactive reset, removed source and live lifecycle")

    try await runYouTubeTests(directory: directory)
    try await runUpdateTests(model: model)

    let countdown = LiveCountdown(); var starts = 0
    countdown.start(interval: .milliseconds(20)) { starts += 1 }
    try verify(countdown.remaining == 3)
    countdown.start(interval: .milliseconds(1)) { starts += 100 }
    countdown.cancel()
    try await Task.sleep(for: .milliseconds(90))
    try verify(starts == 0 && countdown.remaining == nil)
    countdown.start(interval: .milliseconds(20)) { starts += 1 }
    try await Task.sleep(for: .milliseconds(100))
    try verify(starts == 1 && countdown.remaining == nil)
    print("PASS: countdown duplicate start rejection, cancellation and exactly one start; no network output")
}
