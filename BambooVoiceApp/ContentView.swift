import SwiftUI
import UIKit
import WebKit

struct ChatMessage: Identifiable {
    let id = UUID()
    let role: String   // user / assistant
    var text: String
    var raw: String?   // 识别原文（整理前）
}

struct ContentView: View {
    @ObservedObject private var api = APIClient.shared
    @StateObject private var speech = SpeechManager()
    @State private var messages: [ChatMessage] = []
    @State private var showLogin = false
    @State private var isThinking = false
    @State private var showVoicePanel = false
    @State private var voiceCancelled = false
    @State private var dragStartY: CGFloat = 0
    @State private var tab = "chat"
    @State private var showTextView = false
    @State private var textInput = ""

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if api.isLoggedIn { chatView } else { loginGate }

            // 语音按住面板
            if showVoicePanel {
                voicePanel
                    .transition(.move(edge: .bottom))
                    .animation(.easeOut(duration: 0.22), value: showVoicePanel)
            }
        }
        .sheet(isPresented: $showLogin) { LoginSheet().environmentObject(api) }
        .onAppear { speech.requestPermission() }
    }

    // MARK: - 未登录引导
    var loginGate: some View {
        VStack(spacing: 24) {
            Circle().fill(Color(white: 0.16))
                .frame(width: 64, height: 64)
                .overlay(Image(systemName: "circle.circle").font(.system(size: 30)).foregroundColor(.white))
            Text("Bamboo Agent").font(.title2).bold().foregroundColor(.white)
            Text("点下方按钮，用「爱上学」账号登录一次即可")
                .font(.subheadline).foregroundColor(.gray).multilineTextAlignment(.center)
            Button { showLogin = true } label: {
                Text("爱上学账号登录").font(.headline).foregroundColor(.white)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(Color(white: 0.25)).cornerRadius(14)
            }.padding(.horizontal, 40)
        }
    }

    // MARK: - 主界面
    var chatView: some View {
        VStack(spacing: 0) {
            // 顶部
            HStack(spacing: 12) {
                Button { } label: {
                    Image(systemName: "line.3.horizontal").font(.title3).foregroundColor(.white)
                        .frame(width: 40, height: 40).background(Color(white: 0.11)).cornerRadius(13)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bamboo Agent").font(.system(size: 17, weight: .semibold)).foregroundColor(.white)
                    Text("工作模式 · deepseek-v4.1-flash").font(.system(size: 12)).foregroundColor(.gray)
                }
                Spacer()
                Button { newChat() } label: {
                    Image(systemName: "plus").font(.title3).foregroundColor(.white)
                        .frame(width: 40, height: 40).background(Color(white: 0.11)).clipShape(Circle())
                }
                Button { } label: {
                    Image(systemName: "ellipsis").font(.title3).foregroundColor(.white)
                        .frame(width: 40, height: 40).background(Color(white: 0.11)).clipShape(Circle())
                }
            }
            .padding(.horizontal, 16).frame(height: 58)

            // 对话区
            ScrollView {
                if messages.isEmpty {
                    welcomeView
                } else {
                    VStack(spacing: 18) {
                        ForEach(messages) { m in bubble(m) }
                        if isThinking {
                            HStack { ProgressView().tint(.gray); Text("思考中…").foregroundColor(.gray).font(.footnote) }
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.padding()
                }
            }

            // 文字输入浮层
            if showTextView {
                HStack(spacing: 8) {
                    TextField("输入文字…", text: $textInput)
                        .textFieldStyle(.plain).foregroundColor(.white)
                        .padding(12).background(Color(white: 0.16)).cornerRadius(14)
                    Button { let t = textInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !t.isEmpty { textInput=""; showTextView=false; sendAsUser(t, nil) } } label: {
                        Text("发送").foregroundColor(.white).padding(.horizontal, 16)
                            .frame(height: 44).background(Color(white: 0.3)).cornerRadius(14)
                    }
                }.padding(.horizontal, 14).padding(.bottom, 6)
            }

            // 底部大横条「按住说话」
            HStack(spacing: 6) {
                Button { showTextView.toggle() } label: {
                    Image(systemName: "keyboard").font(.system(size: 20)).foregroundColor(.white)
                        .frame(width: 48, height: 48).background(Color(white: 0.16)).clipShape(Circle())
                }
                Spacer()
                Text(speech.isRecording ? "松开结束" : "按住说话")
                    .font(.system(size: 17, weight: .semibold)).foregroundColor(.white)
                if speech.isRecording {
                    Image(systemName: "waveform").foregroundColor(.white)
                }
                Spacer()
                Button { } label: {
                    Image(systemName: "camera").font(.system(size: 20)).foregroundColor(.white)
                        .frame(width: 48, height: 48).background(Color(white: 0.16)).clipShape(Circle())
                }
            }
            .frame(height: 56)
            .padding(.horizontal, 8)
            .background(Color(white: speech.isRecording ? 0.28 : 0.11))
            .cornerRadius(30)
            .padding(.horizontal, 14)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if !speech.isRecording {
                            dragStartY = v.startLocation.y
                            voiceCancelled = false
                            speech.start()
                            withAnimation { showVoicePanel = true }
                        } else if v.location.y - dragStartY > 90 {
                            voiceCancelled = true
                        }
                    }
                    .onEnded { _ in
                        withAnimation { showVoicePanel = false }
                        speech.stop { url in
                            if voiceCancelled { return }
                            guard let url = url else { return }
                            processVoice(url)
                        }
                    }
            )
            .padding(.bottom, 6)

            Text("长按说话 · 松手后云端识别并整理成通顺文字 · 不用键盘输入法")
                .font(.system(size: 11)).foregroundColor(.gray)
                .padding(.bottom, 8)

            // 底部 Tab
            HStack(spacing: 0) {
                tabItem("chat", "bubble.left", "对话")
                tabItem("voice", "mic", "语音模式")
                tabItem("kb", "book", "资料库")
                tabItem("me", "person", "我的")
            }
            .frame(height: 60)
            .overlay(Rectangle().frame(height: 0.5).foregroundColor(Color(white: 0.12)), alignment: .top)

            if !speech.errorMessage.isEmpty {
                Text(speech.errorMessage).font(.caption).foregroundColor(.red)
                    .multilineTextAlignment(.center).padding(.horizontal)
            }
        }
    }

    // MARK: - 欢迎页
    var welcomeView: some View {
        VStack(spacing: 12) {
            Text("Bamboo Agent").font(.system(size: 29, weight: .bold)).foregroundColor(.white)
                + Text("，我帮你").font(.system(size: 29)).foregroundColor(.gray)
            Text("按住下方按钮说话，云端识别并整理后与你对话")
                .font(.system(size: 14)).foregroundColor(.gray)
            VStack(spacing: 10) {
                suggestPill("clock", "深度思考一下这个问题", "请深度思考：")
                suggestPill("magnifyingglass", "联网搜索并总结", "联网搜索并总结：")
                suggestPill("book", "结合我的资料库回答", "结合我的资料库回答：")
                suggestPill("chevron.left.forwardslash.chevron.right", "帮我写一段代码", "帮我写一段代码：")
                Button { } label: {
                    Text("换一换").font(.system(size: 13)).foregroundColor(.gray)
                        .padding(.horizontal, 15).padding(.vertical, 8)
                        .overlay(Capsule().stroke(Color(white: 0.23)))
                }.padding(.top, 2)
            }.padding(.top, 26)
        }.frame(maxWidth: .infinity).padding(.top, 60)
    }

    func suggestPill(_ icon: String, _ label: String, _ preset: String) -> some View {
        Button { showTextView = true; textInput = preset } label: {
            HStack(spacing: 9) {
                Image(systemName: icon).foregroundColor(.gray)
                Text(label).font(.system(size: 14)).foregroundColor(.white)
                Spacer()
            }.padding(.horizontal, 18).padding(.vertical, 11)
            .overlay(Capsule().stroke(Color(white: 0.23)))
        }
    }

    func tabItem(_ key: String, _ icon: String, _ label: String) -> some View {
        Button { tab = key } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 22))
                Text(label).font(.system(size: 10))
            }.foregroundColor(tab == key ? .white : .gray).frame(maxWidth: .infinity)
        }
    }

    // MARK: - 语音面板
    var voicePanel: some View {
        VStack(spacing: 0) {
            Text(voiceCancelled ? "松开取消" : "松手发送，上移取消")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(voiceCancelled ? .red : .white)
                .padding(.top, 24)
            Text(voiceCancelled ? "已取消本次语音" : "正在聆听…")
                .font(.system(size: 13)).foregroundColor(.gray).padding(.top, 5)
            HStack(spacing: 4) {
                ForEach(0..<15, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 3).fill(Color.white)
                        .frame(width: 4, height: CGFloat.random(in: 10...34))
                }
            }.padding(.top, 40)
            Spacer()
            Text("识别后会自动整理成通顺文字")
                .font(.system(size: 15)).foregroundColor(.gray).padding(.bottom, 46)
        }
        .frame(height: 330).frame(maxWidth: .infinity)
        .background(voiceCancelled ? Color(red: 0.2, green: 0.08, blue: 0.08) : Color(white: 0.08))
        .cornerRadius(26, corners: [.topLeft, .topRight])
        .edgesIgnoringSafeArea(.bottom)
    }

    // MARK: - 气泡
    func bubble(_ m: ChatMessage) -> some View {
        VStack(alignment: m.role == "user" ? .trailing : .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 10) {
                if m.role == "assistant" {
                    Text("B").font(.caption2).bold().foregroundColor(.white)
                        .frame(width: 30, height: 30).background(Color(white: 0.23)).clipShape(RoundedRectangle(cornerRadius: 9))
                }
                Text(m.text).font(.body).foregroundColor(.white)
                    .padding(12)
                    .background(m.role == "user" ? Color(white: 0.18) : Color.clear)
                    .cornerRadius(16)
                if m.role == "user" {
                    Text("我").font(.caption2).bold().foregroundColor(.white)
                        .frame(width: 30, height: 30).background(Color(white: 0.18)).clipShape(RoundedRectangle(cornerRadius: 9))
                }
            }
            if let raw = m.raw, raw != m.text {
                Text("识别原文：\(raw)").font(.caption2).foregroundColor(.gray)
                    .multilineTextAlignment(m.role == "user" ? .trailing : .leading)
            }
        }.frame(maxWidth: .infinity, alignment: m.role == "user" ? .trailing : .leading)
    }

    func newChat() { messages.removeAll() }

    // MARK: - 三层云端链路
    func processVoice(_ url: URL) {
        Task {
            do {
                let raw = try await api.transcribe(audioURL: url)
                guard !raw.isEmpty else { return }
                let clean = try await api.polish(raw)
                DispatchQueue.main.async { sendAsUser(clean, raw) }
            } catch {
                DispatchQueue.main.async {
                    messages.append(ChatMessage(role: "assistant", text: "语音处理失败：\(error.localizedDescription)"))
                }
            }
        }
    }

    func sendAsUser(_ text: String, _ raw: String?) {
        messages.append(ChatMessage(role: "user", text: text, raw: raw))
        isThinking = true
        var history: [[String: String]] = []
        for m in messages { history.append(["role": m.role, "content": m.text]) }
        Task {
            do {
                let reply = try await api.send(messages: history)
                DispatchQueue.main.async {
                    messages.append(ChatMessage(role: "assistant", text: reply))
                    isThinking = false
                }
            } catch {
                DispatchQueue.main.async {
                    messages.append(ChatMessage(role: "assistant", text: "请求失败：\(error.localizedDescription)"))
                    isThinking = false
                }
            }
        }
    }
}

// 圆角指定角
extension View {
    func cornerRadius(_ radius: CGFloat, corners: UIRectCorner) -> some View {
        clipShape(RoundedCorner(radius: radius, corners: corners))
    }
}
struct RoundedCorner: Shape {
    var radius: CGFloat = .infinity
    var corners: UIRectCorner = .allCorners
    func path(in rect: CGRect) -> Path {
        let p = UIBezierPath(roundedRect: rect, byRoundingCorners: corners,
                             cornerRadii: CGSize(width: radius, height: radius))
        return Path(p.cgPath)
    }
}

/// 登录页：内嵌网页完成爱上学 SSO
struct LoginSheet: View {
    @EnvironmentObject var api: APIClient
    @Environment(\.dismiss) var dismiss
    @StateObject private var web = LoginWebView()

    var body: some View {
        NavigationView {
            WebViewContainer(web: web)
                .navigationTitle("爱上学登录")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("取消") { dismiss() }
                    }
                }
        }
        .onChange(of: web.loggedIn) { _ in
            if web.loggedIn { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { dismiss() } }
        }
    }
}

struct WebViewContainer: UIViewRepresentable {
    let web: LoginWebView
    func makeUIView(context: Context) -> WKWebView { web.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
