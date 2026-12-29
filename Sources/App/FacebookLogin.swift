import SwiftUI
import WebKit

// Meta's desktop Login dialog returns a token in the fragment of its fixed success URL.
// Keep this navigation in a dedicated, nonpersistent web view without JS bridges.
struct FacebookLogin: Identifiable {
    let id = UUID()
    let appID: String
    let state = UUID().uuidString
    static let callback = "https://www.facebook.com/connect/login_success.html"
    static let scopes = ["pages_show_list", "pages_read_engagement", "pages_manage_posts"]

    init(appID: String) throws {
        guard FacebookAPI.validID(appID) else { throw FacebookIssue.invalid("Informe o ID numérico do aplicativo Meta para desktop.") }
        self.appID = appID
    }
    var url: URL {
        var u = URLComponents(string: "https://www.facebook.com/\(FacebookAPI.version)/dialog/oauth")!
        u.queryItems = [URLQueryItem(name:"client_id",value:appID),
                        URLQueryItem(name:"redirect_uri",value:Self.callback),
                        URLQueryItem(name:"state",value:state),
                        URLQueryItem(name:"scope",value:Self.scopes.joined(separator:",")),
                        URLQueryItem(name:"response_type",value:"token")]
        return u.url!
    }

    func response(_ url: URL) throws -> String? {
        guard let u = URLComponents(url: url, resolvingAgainstBaseURL: false), u.scheme == "https",
              u.host == "www.facebook.com", u.user == nil, u.password == nil, u.port == nil,
              u.percentEncodedPath == "/connect/login_success.html" else { return nil }
        var params = URLComponents()
        params.percentEncodedQuery = u.percentEncodedFragment ?? ""
        let items = params.queryItems ?? []
        let states = items.filter { $0.name == "state" }, tokens = items.filter { $0.name == "access_token" }
        guard states.count == 1, states.first?.value == state, tokens.count == 1,
              let token = tokens.first?.value, FacebookAPI.validToken(token), u.query == nil,
              !items.contains(where: { $0.name == "error" }) else {
            throw FacebookIssue.invalid("Login cancelado ou resposta da Meta inválida. Conecte novamente.")
        }
        return token
    }
}

struct FacebookLoginView: NSViewRepresentable {
    let flow: FacebookLogin
    let completion: (Result<String,Error>) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: flow.url))
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {}
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.navigationDelegate = nil
        view.stopLoading()
    }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        let parent: FacebookLoginView
        init(parent: FacebookLoginView) { self.parent = parent }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url, url.scheme == "https", let host = url.host?.lowercased(),
                  host == "facebook.com" || host.hasSuffix(".facebook.com"), url.user == nil, url.password == nil,
                  url.port == nil || url.port == 443 else { decisionHandler(.cancel); return }
            do {
                if action.targetFrame?.isMainFrame == true, let token = try parent.flow.response(url) {
                    decisionHandler(.cancel)
                    parent.completion(.success(token))
                } else { decisionHandler(.allow) }
            } catch {
                decisionHandler(.cancel)
                parent.completion(.failure(error))
            }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            parent.completion(.failure(FacebookIssue.invalid("Não foi possível abrir o login da Meta. Confira a conexão.")))
        }
    }
}
