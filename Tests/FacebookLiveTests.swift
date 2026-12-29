import Foundation

// The fake transport has no network fallback. Page tokens and simulated ingest
// keys are deliberately different so accidental cross-posts fail the checks.
private final class PageFixture {
    var posts = 0
    var outcome = "ok"
    var queries = 0
    var bodies = [String]()
    var token = "fb-page-fixture"
    var pageID = "123"
    var scheduledTitle = "Ao vivo & café"
    let stream = "rtmps://live-api-s.facebook.com:443/rtmp/ingest-fixture?ds=x%2By&sig=1"
    func send(_ req: URLRequest) async throws -> (Data, Int) {
        queries += 1
        guard let url = req.url else { preconditionFailure() }
        precondition(url.scheme == "https" && url.host == "graph.facebook.com")
        precondition(!url.absoluteString.contains("fixture") && !url.absoluteString.contains("access_token="))
        let auth = req.value(forHTTPHeaderField: "Authorization")
        let base = "/\(FacebookAPI.version)"
        func json(_ body: [String:Any], _ status: Int = 200) -> (Data,Int) { (Data(jsonString(body).utf8), status) }
        if url.path == base + "/me/accounts" {
            precondition(auth == "Bearer user-fixture")
            if url.query?.contains("after=") == true {
                return json(["data":[["id":"222","name":"B","access_token":"other-fixture"]]])
            }
            return json(["data":[["id":pageID,"name":"A","access_token":token]],
                         "paging":["next":"https://example.invalid/never-follow","cursors":["after":"cursor"]]])
        }
        precondition(auth == "Bearer " + token)
        if url.path == base + "/me" { return json(["id":pageID,"name":"A","category":"Education"]) }
        if url.path == base + "/" + pageID + "/live_videos" {
            if req.httpMethod == "POST" {
                posts += 1
                let body = String(decoding: req.httpBody ?? Data(), as: UTF8.self)
                precondition(!body.contains(token) && !body.contains("user-fixture"))
                bodies.append(body)
                switch outcome {
                case "timeout": throw URLError(.timedOut)
                case "denied": return json(["error":["code":200, "message":"PRIVATE \(token)"]],403)
                case "missing": return json(["id":"456"])
                default: return json(["id":"456","secure_stream_url":stream])
                }
            }
            return json(["data":[["id":"456","title":scheduledTitle,"status":"SCHEDULED_LIVE","planned_start_time":1950000000] as [String:Any],
                                 ["id":"789","title":"Encerrada","status":"VOD"]]])
        }
        precondition(url.path == base + "/456")
        return json(["id":"456","from":["id": outcome == "wrong-page" ? "999" : pageID],
                     "title":scheduledTitle,"status": outcome == "finished" ? "VOD" : "SCHEDULED_LIVE",
                     "secure_stream_url":stream])
    }
}

@MainActor func runFacebookLiveTests(_ model: StudioModel, directory: URL) async throws {
    func check(_ ok: @autoclosure () throws -> Bool, line: UInt = #line) throws {
        let result = try ok()
        precondition(result, "Facebook assertion failed at \(line)")
    }
    let login = try FacebookLogin(appID: "123456")
    let success = FacebookLogin.callback + "#access_token=user-fixture&state=" + login.state
    try check(try login.response(URL(string:success)!) == "user-fixture")
    try check((try? FacebookLogin(appID:"abc")) == nil)
    for invalid in [success + "&state=fake", success + "&access_token=other", success.replacingOccurrences(of:login.state,with:"x"),
                    success.replacingOccurrences(of:"www.facebook.com",with:"www.facebook.com.example.org"),
                    success.replacingOccurrences(of:"https:",with:"http:")] {
        try check((try? login.response(URL(string:invalid)!)) == nil)
    }
    try check(!login.url.absoluteString.contains("client_secret"))
    print("PASS: Facebook desktop login validates callback origin and unique state and token")

    let fixture = PageFixture()
    let api = FacebookAPI(send: fixture.send)
    let choices = try await api.pages(userToken:"user-fixture")
    try check(choices.count == 2 && choices.last?.0.id == "222")
    let decoded = try FacebookAPI.connection(fixture.stream,mode:.only)
    try check(decoded.server == FacebookSettings.defaultServer && decoded.key == "ingest-fixture?ds=x%2By&sig=1")
    for bad in ["rtmp://live-api-s.facebook.com/rtmp/a","rtmps://live-api-s.facebook.com.attacker.test/rtmp/a",
                "rtmps://user@live-api-s.facebook.com/rtmp/a","rtmps://live-api-s.facebook.com/rtmp/",
                "rtmps://live-api-s.facebook.com:1234/rtmp/a","rtmps://live-api-s.facebook.com/rtmp/a#test"] {
        try check((try? FacebookAPI.connection(bad,mode:.only)) == nil)
    }
    print("PASS: Facebook cursor pagination and strict RTMPS destination parsing")

    let root = directory.appendingPathComponent("fb-api-test")
    let local = LiveSettingsStore(url:root.appendingPathComponent("live-settings.json"))
    var secrets:[String:String] = [:]
    let vault = LiveKeyVault(read:{secrets[$0] ?? ""}, save:{secrets[$1] = $0}, delete:{secrets[$0] = nil})
    let original = model.liveSettings
    defer { model.pendingLive = nil; model.liveSettings = original; model.error = nil }
    let settings = LiveSettingsModel(model:model,store:local,vault:vault,facebookAPI:api)
    model.liveSettings = settings
    settings.selectDestinations(youtube:false,facebook:.only)
    settings.editFacebookKey("manual-fixture")
    settings.rememberFacebookKey(true)
    try check(!settings.usesFacebookAPI && (try settings.facebookConnection()?.key) == "manual-fixture")
    settings.useFacebookAPI(true)
    let account = settings.meta
    try check((try? settings.facebookConnection()) == nil)
    account.beginLogin(appID:"123456")
    try check(model.updateCheckBlocked && !model.canSwitchProfile)
    guard let flow = account.login else { preconditionFailure() }
    account.finishLogin(flow,result:.success("user-fixture"))
    while account.busy { await Task.yield() }
    try check(account.pages.count == 2 && !account.connected)
    try account.select("123")
    try account.remember(true)
    account.title = fixture.scheduledTitle
    account.details = "Diálogo + café & amigos"
    model.beginLive()
    guard let pending = model.pendingLive else { preconditionFailure("No Facebook API confirmation") }
    try check(pending.facebookOnly && pending.facebook?.key == "" && pending.title == fixture.scheduledTitle)
    try check(fixture.posts == 0)
    account.title = "Título trocado"
    model.confirmLive(pending)
    try check(model.error != nil && model.countdown.remaining == nil && fixture.posts == 0)
    model.error = nil
    account.title = fixture.scheduledTitle
    settings.useFacebookAPI(false)
    try check(try settings.facebookConnection()?.key == "manual-fixture")
    settings.useFacebookAPI(true)
    settings.selectDestinations(youtube:true,facebook:.additional)
    try check(settings.document.usesYouTube && settings.document.destinationCount == 2)
    print("PASS: mode changes keep the manual key, protect MCP and reject stale launch confirmation")

    account.scheduling = true
    account.start = Date().addingTimeInterval(-100)
    try check((try? account.scheduleReview()) == nil)
    account.start = Date().addingTimeInterval(7200)
    account.coverURL = "file:///private/test.jpg"
    try check((try? account.scheduleReview()) == nil)
    account.coverURL = "https://example.org/cover.jpg"
    let draft = try account.scheduleReview()
    account.details += "!"
    do { try await account.schedule(draft); preconditionFailure("Stale schedule sent") } catch {}
    try check(fixture.posts == 0)
    try await account.schedule(account.scheduleReview())
    let body = fixture.bodies[0]
    try check(body.contains("SCHEDULED_LIVE") && body.contains("event_params") && body.contains("start_time") && body.contains("cover.jpg") && body.contains("Diálogo + café & amigos!"))
    try check(account.profile.event?.id == "456")
    let apiConnection = try account.confirmation(mode:.additional)
    let resolved = try await account.prepare(apiConnection)
    var pair = LiveLaunch(channel:"YouTube",title:"Canal",server:"rtmps://example.org",key:"youtube-fixture",facebook:resolved)
    let args = pair.streamArguments(video:settings.video)
    try check(args["key"] as? String == "youtube-fixture" && args.object("facebook").string("key") == decoded.key && !jsonString(args).contains(fixture.token))
    pair.facebook = try await account.prepare(account.confirmation(mode:.only))
    try check(pair.streamArguments(video:settings.video)["server"] == nil && fixture.posts == 1)
    for bad in ["wrong-page","finished"] {
        fixture.outcome = bad
        do { _ = try await account.prepare(apiConnection); preconditionFailure("Invalid remote event used") } catch {}
    }
    print("PASS: schedule review, event cover URL, Page and status checks, dual and single output without duplicate POST")

    let postFixture = PageFixture()
    let uploadAPI = FacebookAPI(send: postFixture.send)
    let withImage = FacebookSchedule(plan:draft.plan, start:draft.start, image:Data([255,216,255,217]), coverURL:"")
    _ = try await uploadAPI.create(plan:draft.plan,token:postFixture.token,schedule:withImage)
    try check(postFixture.bodies[0].contains("schedule_custom_profile_image") && postFixture.bodies[0].contains("Content-Type: image/jpeg"))
    print("PASS: local announcement image posted as JPEG multipart without external hosting")

    let restored = LiveSettingsModel(model:model,store:local,vault:vault,facebookAPI:api)
    try check(restored.usesFacebookAPI && !restored.meta.connected)
    try await restored.meta.restore()
    try check(restored.meta.profile.event?.id == "456")
    for name in ["facebook-api.json","live-settings.json"] {
        let file = try String(contentsOf:root.appendingPathComponent(name),encoding:.utf8)
        try check(!file.contains("fixture") && !file.contains("cover.jpg") && !file.contains("access_token"))
    }
    try account.releaseEvent()
    account.title = "Nova live"
    fixture.outcome = "timeout"
    do { _ = try await account.prepare(account.confirmation(mode:.only)); preconditionFailure() } catch {}
    try check(account.profile.uncertain && (try? account.confirmation(mode:.only)) == nil)
    let afterFailure = FacebookLiveModel(directory:root,vault:vault,api:api)
    try check(afterFailure.profile.uncertain && fixture.posts == 2)
    try await account.refresh()
    try check(account.events.count == 1)
    try account.selectEvent("456")
    try check(!account.profile.uncertain && account.profile.event?.id == "456")
    try account.releaseEvent()
    account.title = "Nova live"
    fixture.outcome = "denied"
    do { _ = try await account.prepare(account.confirmation(mode:.only)); preconditionFailure() }
    catch { try check(!error.localizedDescription.contains(fixture.token)) }
    try check(!account.profile.uncertain)
    fixture.outcome = "ok"
    let immediate = try await account.prepare(account.confirmation(mode:.only))
    try check(immediate.key == decoded.key && fixture.bodies.last!.contains("LIVE_NOW") && !fixture.bodies.last!.contains("event_params"))
    try account.disconnect()
    try check(!account.connected && !secrets.values.contains(fixture.token) && secrets.values.contains("manual-fixture"))
    print("PASS: Facebook Page restore, secret isolation, uncertain creation recovery, error redaction and immediate live")
}
