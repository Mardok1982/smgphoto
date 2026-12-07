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
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 900, height: 820)

        Settings {
            SettingsView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        DocumentStore.shared.enqueueOpen(urls)
    }
}

/// Passa i documenti alle nuove finestre e gestisce i file aperti dal Finder.
final class DocumentStore {
    static let shared = DocumentStore()
    private var pending: [UUID: EditorDocument] = [:]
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
