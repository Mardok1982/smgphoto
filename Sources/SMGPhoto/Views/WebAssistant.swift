import SwiftUI
import AppKit
import WebKit

/// ChatGPT e Claude dentro Foldoki Studio: si usa l'abbonamento (anche per generare immagini)
/// senza uscire dal programma. Le immagini scaricate o copiate arrivano nel documento.
@MainActor
final class WebAssistantModel: NSObject, ObservableObject {
    static let shared = WebAssistantModel()

    @Published var service: ChatApp = .chatGPT
    @Published var pendingImage: CGImage?
    @Published var status: String?
    weak var targetDoc: EditorDocument?

    private var webViews: [ChatApp: WKWebView] = [:]
    private var pollTimer: Timer?
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var downloads: [ObjectIdentifier: URL] = [:]

    /// Si presenta come Safari: alcuni accessi rifiutano i browser "incorporati".
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    func webView(for app: ChatApp) -> WKWebView {
        if let w = webViews[app] { return w }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()      // l'accesso resta salvato tra un avvio e l'altro
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        let w = WKWebView(frame: .zero, configuration: config)
        w.customUserAgent = Self.userAgent
        w.allowsBackForwardNavigationGestures = true
        w.navigationDelegate = self
        w.uiDelegate = self
        w.load(URLRequest(url: app.url))
        webViews[app] = w
        return w
    }

    /// Apre il servizio, eventualmente con un prompt già scritto.
    func open(_ app: ChatApp, prompt: String? = nil, for doc: EditorDocument?) {
        if let doc { targetDoc = doc }
        service = app
        let w = webView(for: app)
        if let p = prompt, !p.isEmpty {
            var comps = URLComponents(url: app.url, resolvingAgainstBaseURL: false)!
            comps.queryItems = [URLQueryItem(name: "q", value: p)]
            if let u = comps.url { w.load(URLRequest(url: u)) }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(p, forType: .string)
            lastChangeCount = pb.changeCount
        }
    }

    /// Copia l'immagine del documento negli appunti, pronta da incollare (⌘V) nella chat.
    func copyDocumentImage() {
        guard let doc = targetDoc, let full = doc.flattenedImage() else {
            status = "Nessun documento aperto da copiare."
            return
        }
        var img = full
        if let sel = doc.selection, let c = IU.crop(full, to: sel.bounds.integral) { img = c }
        let pb = NSPasteboard.general
        pb.clearContents()
        if let png = IU.png(img) { pb.setData(png, forType: .png) }
        pb.writeObjects([NSImage(cgImage: img, size: .zero)])
        lastChangeCount = pb.changeCount
        status = "Immagine copiata: fai clic nella casella della chat e premi ⌘V."
    }

    // MARK: Appunti: le immagini copiate dalla chat vengono proposte come livello

    func startWatchingPasteboard() {
        lastChangeCount = NSPasteboard.general.changeCount
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPasteboard() }
        }
    }

    func stopWatchingPasteboard() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func checkPasteboard() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChangeCount else { return }
        lastChangeCount = pb.changeCount
        guard let ns = NSImage(pasteboard: pb),
              let cg = ns.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let img = IU.normalize(cg) else { return }
        pendingImage = img
    }

    // MARK: Importazione nel documento

    func importImage(_ img: CGImage, openWindow: OpenWindowAction) {
        if let doc = targetDoc {
            if doc.isEmpty {
                doc.loadImageDocument(img, name: "Immagine \(service.title)")
            } else {
                doc.checkpoint("Immagine da \(service.title)")
                doc.addImageLayer(img, name: service.title, fitToCanvas: true)
            }
            status = "Immagine aggiunta a «\(doc.displayName)» come nuovo livello."
        } else {
            let nd = EditorDocument()
            nd.loadImageDocument(img, name: "Immagine \(service.title)")
            targetDoc = nd
            openWindow(id: "editor", value: DocumentStore.shared.register(nd))
            status = "Immagine aperta in un nuovo documento."
        }
        pendingImage = nil
    }

    fileprivate var openWindowForDownloads: OpenWindowAction?

    private func finishedDownload(_ url: URL) {
        defer { try? FileManager.default.removeItem(at: url) }
        guard let img = IU.loadImage(url: url) else {
            status = "File scaricato, ma non è un'immagine."
            return
        }
        if let ow = openWindowForDownloads {
            importImage(img, openWindow: ow)
        } else {
            pendingImage = img
        }
    }
}

extension ChatApp {
    var title: String { self == .chatGPT ? "ChatGPT" : "Claude" }
}

// MARK: - Navigazione, finestre, caricamento file, download

extension WebAssistantModel: WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        navigationAction.shouldPerformDownload ? .download : .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    /// Finestre a comparsa (es. accesso con Apple/Google): si aprono nella stessa vista.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }

    /// Pulsante "carica file" della chat.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.urls : nil
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smgphoto-\(UUID().uuidString)-\(suggestedFilename)")
        downloads[ObjectIdentifier(download)] = url
        return url
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        finishedDownload(url)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloads.removeValue(forKey: ObjectIdentifier(download))
        status = "Download non riuscito: \(error.localizedDescription)"
    }
}

// MARK: - Finestra

struct WebAssistantView: View {
    @ObservedObject private var model = WebAssistantModel.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("", selection: $model.service) {
                    Text("ChatGPT").tag(ChatApp.chatGPT)
                    Text("Claude").tag(ChatApp.claude)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
                Button { model.webView(for: model.service).goBack() } label: { Image(systemName: "chevron.left") }
                    .help("Indietro")
                Button { model.webView(for: model.service).reload() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Ricarica")
                Button { model.webView(for: model.service).load(URLRequest(url: model.service.url)) } label: { Image(systemName: "square.and.pencil") }
                    .help("Nuova chat")
                Spacer()
                Button {
                    model.copyDocumentImage()
                } label: { Label("Copia immagine del documento", systemImage: "doc.on.doc") }
                    .help("Poi incollala nella chat con ⌘V")
                Button {
                    NSWorkspace.shared.open(model.webView(for: model.service).url ?? model.service.url)
                } label: { Image(systemName: "safari") }
                    .help("Apri nel browser")
            }
            .padding(8)
            .controlSize(.small)

            if let img = model.pendingImage {
                HStack(spacing: 12) {
                    Image(decorative: IU.thumbnail(img, maxSize: 120), scale: 1)
                        .resizable().aspectRatio(contentMode: .fit).frame(height: 44)
                    Text("Hai copiato un'immagine. La aggiungo al documento?")
                    Spacer()
                    Button("Aggiungi come livello") { model.importImage(img, openWindow: openWindow) }
                        .buttonStyle(.borderedProminent)
                    Button("Ignora") { model.pendingImage = nil }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.2))
            }

            if let s = model.status {
                HStack {
                    Text(s).font(.caption)
                    Spacer()
                    Button { model.status = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.06))
            }

            WebViewHost(webView: model.webView(for: model.service))
                .id(model.service)

            Text("Accedi una volta con il tuo account: resta salvato. Per portare un'immagine in Foldoki Studio usa «Scarica» nella chat, oppure clic destro ▸ Copia immagine.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(6)
        }
        .frame(minWidth: 720, minHeight: 640)
        .onAppear {
            model.openWindowForDownloads = openWindow
            model.startWatchingPasteboard()
        }
        .onDisappear { model.stopWatchingPasteboard() }
    }
}

struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
