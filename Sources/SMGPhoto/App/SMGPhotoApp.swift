import SwiftUI
import AppKit
import Combine

struct SMGPhotoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup(id: "editor", for: UUID.self) { $docID in
            EditorWindow(docID: docID)
        }
        .commands { AppCommands() }

        Window("ChatGPT e Claude", id: "web-assistant") {
            WebAssistantView()
                .buttonStyle(FoldokiButtonStyle())
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 900, height: 820)

        Settings {
            SettingsView()
                .buttonStyle(FoldokiButtonStyle())
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSWindow.allowsAutomaticWindowTabbing = true
        NSApp.activate(ignoringOtherApps: true)
    }

    /// ⌘Q: chiede di salvare i documenti modificati.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for doc in DocumentStore.shared.openDocuments where doc.isDirty && !doc.isEmpty {
            if !doc.confirmClose() { return .terminateCancel }
        }
        return .terminateNow
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        DocumentStore.shared.enqueueOpen(urls)
    }
}

/// Passa i documenti alle nuove finestre e gestisce i file aperti dal Finder.
final class DocumentStore {
    static let shared = DocumentStore()
    private var pending: [UUID: EditorDocument] = [:]
    private var open = NSHashTable<EditorDocument>.weakObjects()

    func trackOpen(_ d: EditorDocument) { open.add(d) }
    var openDocuments: [EditorDocument] { open.allObjects }
    private var queue: [URL] = []
    let openRequests = PassthroughSubject<Void, Never>()

    func register(_ d: EditorDocument) -> UUID {
        pending[d.id] = d
        return d.id
    }

    func take(_ id: UUID?) -> EditorDocument? {
        guard let id else { return nil }
        return pending.removeValue(forKey: id)
    }

    func enqueueOpen(_ urls: [URL]) {
        queue.append(contentsOf: urls)
        openRequests.send()
    }

    func popQueued() -> URL? { queue.isEmpty ? nil : queue.removeFirst() }
}

/// Apertura di documenti e nuove finestre (usata da menu, schermata iniziale e Finder).
@MainActor
enum WindowRouter {
    static func newDocument(current: EditorDocument?, openWindow: OpenWindowAction) {
        if let d = current, d.isEmpty {
            d.activeSheet = .newDocument
        } else {
            let nd = EditorDocument()
            nd.activeSheet = .newDocument
            openWindow(id: "editor", value: DocumentStore.shared.register(nd))
        }
    }

    static func openPanel(current: EditorDocument?, openWindow: OpenWindowAction) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [SMGPhotoFile.utType, .image]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        var target = current
        for url in panel.urls {
            open(url, into: target, openWindow: openWindow)
            target = nil
        }
    }

    static func open(_ url: URL, into current: EditorDocument?, openWindow: OpenWindowAction) {
        if let d = current, d.isEmpty {
            _ = d.load(url: url)
        } else {
            let nd = EditorDocument()
            if nd.load(url: url) {
                openWindow(id: "editor", value: DocumentStore.shared.register(nd))
            } else if let msg = nd.alertMessage {
                current?.alert(msg)
            }
        }
    }

    static func pasteNew(current: EditorDocument?, openWindow: OpenWindowAction) {
        if let d = current, d.isEmpty {
            d.paste()
        } else {
            let nd = EditorDocument()
            nd.paste()
            if !nd.isEmpty { openWindow(id: "editor", value: DocumentStore.shared.register(nd)) }
        }
    }
}

/// Se si sta scrivendo in un campo di testo, i comandi di modifica vanno al campo e non al documento.
@MainActor
enum TextFocus {
    static var isEditingText: Bool { NSApp.keyWindow?.firstResponder is NSText }

    static func send(_ action: String) -> Bool {
        guard isEditingText else { return false }
        return NSApp.sendAction(Selector(action), to: nil, from: nil)
    }
}

/// Punto di ingresso: `SMGPhoto --selftest` esegue i controlli automatici senza interfaccia.
@main
@MainActor
enum Entry {
    static func main() {
        if CommandLine.arguments.contains("--selftest") {
            let ok = SelfTest.run()
            exit(ok ? 0 : 1)
        }
        SMGPhotoApp.main()
    }
}

/// Accesso alla finestra di un documento: schede come Photoshop e conferma prima di chiudere.
struct WindowConfigurator: NSViewRepresentable {
    let doc: EditorDocument

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async {
            MainActor.assumeIsolated { configure(v.window) }
        }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let dirty = doc.isDirty && !doc.isEmpty
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let w = nsView.window else { return }
                if w.isDocumentEdited != dirty { w.isDocumentEdited = dirty }
                if !(w.delegate is CloseGuard) { configure(w) }
            }
        }
    }

    private func configure(_ window: NSWindow?) {
        guard let w = window else { return }
        let firstTime = w.tabbingIdentifier != "SMGPhotoDocument"
        w.tabbingMode = .preferred
        w.tabbingIdentifier = "SMGPhotoDocument"
        if firstTime {
            // Come Photoshop: ogni nuovo documento si apre come scheda della finestra già aperta.
            if let other = NSApp.windows.first(where: { $0 !== w && $0.isVisible && $0.tabbingIdentifier == "SMGPhotoDocument" }),
               !(other.tabbedWindows?.contains(w) ?? false) {
                other.addTabbedWindow(w, ordered: .above)
                w.makeKeyAndOrderFront(nil)
            }
            // Barra delle schede sempre visibile.
            if let group = w.tabGroup, !group.isTabBarVisible { w.toggleTabBar(nil) }
        }
        if !(w.delegate is CloseGuard) {
            let guardian = CloseGuard(doc: doc, original: w.delegate)
            objc_setAssociatedObject(w, &CloseGuard.key, guardian, .OBJC_ASSOCIATION_RETAIN)
            w.delegate = guardian
        }
    }
}

/// Si mette davanti al delegato della finestra creato da SwiftUI: chiede di salvare e poi inoltra tutto il resto.
final class CloseGuard: NSObject, NSWindowDelegate {
    nonisolated(unsafe) static var key = 0
    weak var doc: EditorDocument?
    weak var original: NSWindowDelegate?

    init(doc: EditorDocument, original: NSWindowDelegate?) {
        self.doc = doc
        self.original = original
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let ok: Bool = MainActor.assumeIsolated {
            guard let d = doc, d.isDirty, !d.isEmpty else { return true }
            return d.confirmClose()
        }
        if !ok { return false }
        return original?.windowShouldClose?(sender) ?? true
    }

    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let o = original, o.responds(to: aSelector) { return o }
        return super.forwardingTarget(for: aSelector)
    }
}
