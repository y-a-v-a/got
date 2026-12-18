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
    @AppStorage(backgroundKey) private var backgroundHex = defaultBackground
    private var inputStyle = SideStyle(.input)
    private var outputStyle = SideStyle(.output)

    var body: some View {
        let background = Color(hex: backgroundHex) ?? Color(hex: defaultBackground)!
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(chat.messages) {
                            MessageRow(message: $0, look: $0.fromUser ? inputStyle.look : outputStyle.look)
                        }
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

            TextField("", text: $input, prompt: Text("got").foregroundStyle(inputStyle.color.opacity(0.75)))
                .textFieldStyle(.plain)
                .font(inputStyle.font)
                .foregroundStyle(inputStyle.color)
                .focused($focused)
                .onSubmit {
                    chat.send(input)
                    input = ""
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
        }
        .tint(inputStyle.color)
        .background(background)
        .preferredColorScheme(.dark)
        .background(WindowConfigurator(alwaysOnTop: alwaysOnTop, background: background))
        .onAppear { focused = true }
    }
}

struct Look {
    let font: Font
    let color: Color
}

struct MessageRow: View {
    let message: Message
    let look: Look

    var body: some View {
        let waiting = !message.done && message.text.isEmpty
        Text(waiting ? "…" : message.text)
            .font(look.font)
            .foregroundStyle(waiting ? look.color.opacity(0.4) : look.color)
            .multilineTextAlignment(message.fromUser ? .trailing : .leading)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: message.fromUser ? .trailing : .leading)
            .padding(message.fromUser ? .leading : .trailing, 48)
            .padding(.top, message.fromUser ? 18 : 0)
    }
}

let fontSize: CGFloat = 15
let backgroundKey = "backgroundColor"
let defaultBackground = "#000000FF"

enum Side: String {
    case input, output

    var fontKey: String { rawValue + "Font" }
    var weightKey: String { rawValue + "Weight" }
    var colorKey: String { rawValue + "Color" }
    var defaultColor: String { self == .input ? "#FFFFFF66" : "#FFFFFFFF" }
    var keys: [String] { [fontKey, weightKey, colorKey] }
}

enum Weight: String, CaseIterable, Identifiable {
    case ultraLight, thin, light, regular, medium, semibold, bold, heavy, black

    var id: Self { self }

    var label: String {
        switch self {
        case .ultraLight: "Ultra Light"
        case .thin: "Thin"
        case .light: "Light"
        case .regular: "Regular"
        case .medium: "Medium"
        case .semibold: "Semibold"
        case .bold: "Bold"
        case .heavy: "Heavy"
        case .black: "Black"
        }
    }

    var nsWeight: NSFont.Weight {
        switch self {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        }
    }
}

struct SideStyle: DynamicProperty {
    private let side: Side
    @AppStorage private var family: String
    @AppStorage private var weight: Weight
    @AppStorage private var colorHex: String

    init(_ side: Side) {
        self.side = side
        _family = AppStorage(wrappedValue: "", side.fontKey)
        _weight = AppStorage(wrappedValue: .semibold, side.weightKey)
        _colorHex = AppStorage(wrappedValue: side.defaultColor, side.colorKey)
    }

    var font: Font { Font(makeFont(family: family, weight: weight)) }
    var color: Color { Color(hex: colorHex) ?? Color(hex: side.defaultColor)! }
    var look: Look { Look(font: font, color: color) }

    var familyBinding: Binding<String> { $family }
    var weightBinding: Binding<Weight> { $weight }
    var colorBinding: Binding<Color> { colorBindingFor($colorHex, fallback: side.defaultColor) }
}

func makeFont(family: String, weight: Weight) -> NSFont {
    if !family.isEmpty {
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family,
            .traits: [NSFontDescriptor.TraitKey.weight: weight.nsWeight],
        ])
        if let font = NSFont(descriptor: descriptor, size: fontSize), font.familyName == family {
            return font
        }
    }
    return .systemFont(ofSize: fontSize, weight: weight.nsWeight)
}

func colorBindingFor(_ hex: Binding<String>, fallback: String) -> Binding<Color> {
    Binding(
        get: { Color(hex: hex.wrappedValue) ?? Color(hex: fallback)! },
        set: { hex.wrappedValue = $0.hex }
    )
}

extension Color {
    init?(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 8, let value = UInt64(digits, radix: 16) else { return nil }
        self.init(
            .sRGB,
            red: Double((value >> 24) & 0xFF) / 255,
            green: Double((value >> 16) & 0xFF) / 255,
            blue: Double((value >> 8) & 0xFF) / 255,
            opacity: Double(value & 0xFF) / 255
        )
    }

    var hex: String {
        guard let color = NSColor(self).usingColorSpace(.sRGB) else { return "#FFFFFFFF" }
        let parts = [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
        return "#" + parts.map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }
}

struct WindowConfigurator: NSViewRepresentable {
    let alwaysOnTop: Bool
    let background: Color

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.level = alwaysOnTop ? .floating : .normal
            window.backgroundColor = NSColor(background)
            window.isMovableByWindowBackground = true
        }
    }
}

struct SettingsView: View {
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false
    @AppStorage(backgroundKey) private var backgroundHex = defaultBackground
    private var inputStyle = SideStyle(.input)
    private var outputStyle = SideStyle(.output)
    private let families = (CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? [])
        .filter { !$0.hasPrefix(".") }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    var body: some View {
        Form {
            Section("Window") {
                ColorPicker(
                    "Background",
                    selection: colorBindingFor($backgroundHex, fallback: defaultBackground),
                    supportsOpacity: false
                )
                Toggle("Always on top", isOn: $alwaysOnTop)
            }
            styleSection("Your messages", inputStyle)
            styleSection("got's replies", outputStyle)
            Section {
                Button("Reset appearance") {
                    for key in [backgroundKey] + Side.input.keys + Side.output.keys {
                        UserDefaults.standard.removeObject(forKey: key)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .fixedSize()
    }

    private func styleSection(_ title: String, _ style: SideStyle) -> some View {
        Section(title) {
            Picker("Font", selection: style.familyBinding) {
                Text("System").tag("")
                Divider()
                ForEach(families, id: \.self) { Text($0).tag($0) }
            }
            Picker("Weight", selection: style.weightBinding) {
                ForEach(Weight.allCases) { Text($0.label).tag($0) }
            }
            ColorPicker("Color", selection: style.colorBinding)
        }
    }
}
