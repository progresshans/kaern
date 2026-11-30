import AppKit
import KaernKit
import SwiftUI

/// The window that asks what ssh asks (`AskpassCenter`), over Kaern's windows. It isn't a sheet of one window: a
/// question can come from a repository no window shows (Fetch All).
@MainActor
final class AskpassWindowController: NSWindowController, NSWindowDelegate {
    static let shared = AskpassWindowController()
    private let hosting: KaernHostingView<AnyView>

    private init() {
        let window = AppWindow(contentRect: NSRect(x: 0, y: 0, width: z(440), height: z(200)),
                               styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "SSH"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.isMovableByWindowBackground = true
        hosting = KaernHostingView(rootView: AnyView(AskpassView(center: AskpassCenter.shared).zoomed()))
        // The title bar is see-through and empty: the question starts at the window's top, and its size is the
        // question's.
        hosting.safeAreaRegions = []
        window.contentView = hosting
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows the question, near the top of the window in front (centered without one).
    func show(_ question: AskpassCenter.Question) {
        guard let window else { return }
        hosting.layoutSubtreeIfNeeded()
        window.setContentSize(hosting.fittingSize)
        let front = NSApp.mainWindow ?? NSApp.orderedWindows.first { $0 is KaernWindow && $0.isVisible }
        if let front {
            let frame = front.frame
            window.setFrameOrigin(NSPoint(x: frame.midX - window.frame.width / 2, y: frame.maxY - window.frame.height - z(110)))
        } else {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        #if DEBUG
        if TestSession.stem != nil { return }
        #endif
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    }

    func hide() {
        window?.orderOut(nil)
    }
}

/// One question: what it's for, the field or the key's fingerprint, and the buttons.
struct AskpassView: View {
    @Bindable var center: AskpassCenter
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if let question = center.current {
                content(question)
                    .id(question.id)
                    .onAppear {
                        text = ""
                        focused = true
                    }
            } else {
                Color.clear.frame(width: z(440), height: z(1))
            }
        }
    }

    private func content(_ question: AskpassCenter.Question) -> some View {
        VStack(alignment: .leading, spacing: z(14)) {
            HStack(alignment: .top, spacing: z(14)) {
                Image(systemName: symbol(question.kind))
                    .font(.system(size: z(26), weight: .regular))
                    .foregroundStyle(K.accent)
                    .frame(width: z(34))
                VStack(alignment: .leading, spacing: z(5)) {
                    Text(title(question))
                        .font(.system(size: z(13.5), weight: .semibold))
                    Text(detail(question))
                        .font(.system(size: z(12)))
                        .foregroundStyle(K.label2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if case .newHost(_, let type, let fingerprint) = question.kind, let fingerprint {
                VStack(alignment: .leading, spacing: z(3)) {
                    Text((type.map { $0 + " " } ?? "") + "key fingerprint")
                        .font(.system(size: z(10.5)))
                        .foregroundStyle(K.label2)
                    Text(fingerprint)
                        .font(.system(size: z(11), design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .textSelection(.enabled)
                }
                    .padding(.horizontal, z(10))
                    .padding(.vertical, z(8))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: z(6), style: .continuous).fill(K.field))
                    .overlay(RoundedRectangle(cornerRadius: z(6), style: .continuous).strokeBorder(K.sepStrong, lineWidth: 0.5))
                    .padding(.leading, z(48))
            }
            if needsText(question.kind) {
                VStack(alignment: .leading, spacing: z(8)) {
                    SecureField(fieldLabel(question.kind), text: $text)
                        .textFieldStyle(.roundedBorder)
                        .focused($focused)
                        .onSubmit { submit(question) }
                    if question.retry {
                        Text("That passphrase didn’t unlock the key. Try again.")
                            .font(.system(size: z(11.5)))
                            .foregroundStyle(K.err)
                    }
                    if case .passphrase = question.kind {
                        Toggle("Remember in my Keychain", isOn: $center.remember)
                            .toggleStyle(.checkbox)
                            .font(.system(size: z(12)))
                    }
                }
                .padding(.leading, z(48))
            }
            HStack(spacing: z(8)) {
                Spacer()
                if case .touch = question.kind {
                    Button("Hide") { center.cancel() }
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button("Cancel") { center.cancel() }
                        .keyboardShortcut(.cancelAction)
                    Button(confirmTitle(question.kind)) { submit(question) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(needsText(question.kind) && text.isEmpty)
                }
            }
        }
        .padding(EdgeInsets(top: z(22), leading: z(20), bottom: z(18), trailing: z(20)))
        .frame(width: z(440))
    }

    private func submit(_ question: AskpassCenter.Question) {
        if needsText(question.kind) {
            guard !text.isEmpty else { return }
            center.respond(text)
        } else {
            center.respond(nil)
        }
    }

    private func needsText(_ kind: AskpassQuestion) -> Bool {
        switch kind {
        case .passphrase, .pin, .other: true
        default: false
        }
    }

    private func symbol(_ kind: AskpassQuestion) -> String {
        switch kind {
        case .passphrase: "key.fill"
        case .newHost: "server.rack"
        case .pin, .touch: "touchid"
        default: "lock.fill"
        }
    }

    private func title(_ question: AskpassCenter.Question) -> String {
        switch question.kind {
        case .passphrase: "Unlock your SSH key"
        case .newHost(let host, _, _): "Connect to \(host)?"
        case .pin: "Enter your security key’s PIN"
        case .touch: "Touch your security key"
        case .confirm(let message): message
        case .gitCredential(let message), .other(let message): message
        }
    }

    private func detail(_ question: AskpassCenter.Question) -> String {
        let doing = question.repository.isEmpty ? question.action : "\(question.action) in \(question.repository)"
        switch question.kind {
        case .passphrase(let key):
            return "\(doing) needs the passphrase of \(Formatters.abbreviatedPath(key))."
        case .newHost(let host, _, _):
            return "Kaern hasn’t connected to \(host) before. Check that the key below is the one \(host) publishes; once you connect, ssh remembers it."
        case .pin(let key):
            return "\(doing) uses \(Formatters.abbreviatedPath(key))."
        case .touch(let message):
            return message
        case .confirm, .gitCredential, .other:
            return "ssh asks for \(doing)."
        }
    }

    private func fieldLabel(_ kind: AskpassQuestion) -> String {
        switch kind {
        case .passphrase: "Passphrase"
        case .pin: "PIN"
        default: "Answer"
        }
    }

    private func confirmTitle(_ kind: AskpassQuestion) -> String {
        switch kind {
        case .passphrase: "Unlock"
        case .newHost: "Connect"
        case .confirm: "Allow"
        default: "OK"
        }
    }
}
