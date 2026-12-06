import Foundation
import WebKit

/// 与用户自己的 Open WebUI（Bamboo Agent）服务器通信
class APIClient: ObservableObject {
    static let shared = APIClient()

    let server = "https://openwebui.dev.aishangxue.site:60443"
    let model = "zxedu.deepseek-v4.1-flash"

    @Published var token: String {
        didSet { UserDefaults.standard.set(token, forKey: "ow_token") }
    }

    init() {
        self.token = UserDefaults.standard.string(forKey: "ow_token") ?? ""
    }

    var isLoggedIn: Bool { !token.isEmpty }

    func logout() { token = "" }

    private func authorizedRequest(_ url: URL) -> URLRequest {
        var req = URLRequest(url: url)
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return req
    }

    private func dataTask(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let result: (Data, HTTPURLResponse) = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(Data, HTTPURLResponse), Error>) in
            URLSession.shared.dataTask(with: req) { data, response, error in
                if let error = error { cont.resume(throwing: error); return }
                guard let http = response as? HTTPURLResponse else {
                    cont.resume(throwing: NSError(domain: "resp", code: -1)); return
                }
                cont.resume(returning: (data ?? Data(), http))
            }.resume()
        }
        let (data, resp) = result
        guard resp.statusCode == 200 else {
            let txt = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "http", code: resp.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: txt])
        }
        return (data, resp)
    }

    /// 第一层：云端语音识别（Whisper），上传录音文件
    func transcribe(audioURL: URL) async throws -> String {
        guard let url = URL(string: server + "/api/v1/audio/transcriptions") else {
            throw NSError(domain: "url", code: -1)
        }
        var req = authorizedRequest(url)
        req.httpMethod = "POST"

        let boundary = "Boundary-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let audioData = try Data(contentsOf: audioURL)
        let ext = audioURL.pathExtension.isEmpty ? "m4a" : audioURL.pathExtension
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"voice.\(ext)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/\(ext)\r\n\r\n".data(using: .utf8)!)
        body.append(audioData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body

        let (data, _) = try await dataTask(req)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        return json["text"] as? String ?? ""
    }

    /// 第二层：结合上下文把口语化识别结果整理成通顺文字
    func polish(_ raw: String) async throws -> String {
        guard let url = URL(string: server + "/api/chat/completions") else {
            throw NSError(domain: "url", code: -1)
        }
        var req = authorizedRequest(url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": model,
            "stream": false,
            "messages": [
                ["role": "system", "content": "你是中文语音识别文字校正助手。语音识别常有同音错别字、无标点、口语赘词。请把原文整理成通顺规范的中文：纠正同音/近音错字，补标点，删赘词，保留原意与学科术语，只输出整理后的文字，不要解释、不要引号。"],
                ["role": "user", "content": raw]
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await dataTask(req)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        if let choices = json["choices"] as? [[String: Any]],
           let first = choices.first,
           let msg = first["message"] as? [String: Any],
           let content = msg["content"] as? String {
            return content.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return raw
    }

    /// 第三层：与模型对话
    func send(messages: [[String: String]]) async throws -> String {
        guard let url = URL(string: server + "/api/chat/completions") else {
            throw NSError(domain: "url", code: -1)
        }
        var req = authorizedRequest(url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["model": model, "messages": messages, "stream": false]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await dataTask(req)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        if let choices = json["choices"] as? [[String: Any]],
           let first = choices.first,
           let msg = first["message"] as? [String: Any],
           let content = msg["content"] as? String {
            return content
        }
        throw NSError(domain: "parse", code: -2)
    }
}

/// 内嵌网页完成「爱上学」SSO 登录，登录后从 localStorage 读取 token
class LoginWebView: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler {
    let webView: WKWebView
    @Published var status = "正在打开登录页…"
    @Published var loggedIn = false

    override init() {
        let config = WKWebViewConfiguration()
        let content = WKUserContentController()
        let script = WKUserScript(source: """
            (function(){
              function report(){
                var t = localStorage.getItem('token');
                if(t){ window.webkit.messageHandlers.tokenHook.postMessage(t); }
              }
              var _set = Storage.prototype.setItem;
              Storage.prototype.setItem = function(k,v){ _set.call(this,k,v); if(k==='token') report(); };
              setInterval(report, 1500);
              report();
            })();
            """, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        content.addUserScript(script)
        self.webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        content.add(self, name: "tokenHook")
        self.webView.navigationDelegate = self
        load()
    }

    func load() {
        if let url = URL(string: APIClient.shared.server) {
            webView.load(URLRequest(url: url))
        }
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        if let tok = message.body as? String, !tok.isEmpty {
            DispatchQueue.main.async {
                APIClient.shared.token = tok
                self.loggedIn = true
                self.status = "登录成功"
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        status = "请在页面内完成「爱上学」登录"
    }
}
