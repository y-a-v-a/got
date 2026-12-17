import AppKit
import SwiftUI

@main
struct GotApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("got", id: "chat") {
            ChatView()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 420, height: 520)

        Settings {
            SettingsView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct Message: Identifiable {
    let id = UUID()
    let fromUser: Bool
    var text: String
    var done: Bool
}

@MainActor
final class Chat: ObservableObject {
    @Published private(set) var messages: [Message] = []
    private var output: [UUID: Data] = [:]

    func send(_ input: String) {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        messages.append(Message(fromUser: true, text: query, done: true))
        let reply = Message(fromUser: false, text: "", done: false)
        messages.append(reply)
        run(query, replyID: reply.id)
    }

    private func run(_ query: String, replyID id: UUID) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-ilc", "exec got \"$@\"", "got", query]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    data.isEmpty ? self.finish(id) : self.append(data, to: id)
                }
            }
        }

        do {
            try process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            update(id) { $0.text = error.localizedDescription; $0.done = true }
        }
    }

    private func append(_ data: Data, to id: UUID) {
        output[id, default: Data()].append(data)
        guard let text = String(data: output[id]!, encoding: .utf8) else { return }
        update(id) { $0.text = text }
    }

    private func finish(_ id: UUID) {
        let text = String(decoding: output.removeValue(forKey: id) ?? Data(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        update(id) { $0.text = text.isEmpty ? "nothing." : text; $0.done = true }
    }

    private func update(_ id: UUID, _ change: (inout Message) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }
}

struct ChatView: View {
    @StateObject private var chat = Chat()
    @State private var input = ""
    @FocusState private var focused: Bool
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(chat.messages) { MessageRow(message: $0) }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 40)
                }
                .scrollIndicators(.never)
                .onChange(of: chat.messages.last?.text) {
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }

            TextField("", text: $input, prompt: Text("got").foregroundStyle(.white.opacity(0.3)))
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit {
                    chat.send(input)
                    input = ""
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
        }
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(.white)
        .tint(.white)
        .background(.black)
        .preferredColorScheme(.dark)
        .background(WindowConfigurator(alwaysOnTop: alwaysOnTop))
        .onAppear { focused = true }
    }
}

struct MessageRow: View {
    let message: Message

    var body: some View {
        let waiting = !message.done && message.text.isEmpty
        Text(waiting ? "…" : message.text)
            .foregroundStyle(message.fromUser || waiting ? .white.opacity(0.4) : .white)
            .multilineTextAlignment(message.fromUser ? .trailing : .leading)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: message.fromUser ? .trailing : .leading)
            .padding(message.fromUser ? .leading : .trailing, 48)
            .padding(.top, message.fromUser ? 18 : 0)
    }
}

struct WindowConfigurator: NSViewRepresentable {
    let alwaysOnTop: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.level = alwaysOnTop ? .floating : .normal
            window.backgroundColor = .black
            window.isMovableByWindowBackground = true
        }
    }
}

struct SettingsView: View {
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false

    var body: some View {
        Form {
            Toggle("Always on top", isOn: $alwaysOnTop)
        }
        .padding(24)
        .frame(width: 260)
    }
}
