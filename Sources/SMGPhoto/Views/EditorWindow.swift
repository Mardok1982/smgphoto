import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct EditorWindow: View {
    @StateObject private var doc: EditorDocument
    @Environment(\.openWindow) private var openWindow

    init(docID: UUID?) {
        _doc = StateObject(wrappedValue: DocumentStore.shared.take(docID) ?? EditorDocument())
    }

    var body: some View {
        Group {
            if doc.isEmpty {
                WelcomeView(doc: doc)
            } else {
                EditorView(doc: doc)
            }
        }
        .frame(minWidth: 1050, minHeight: 680)
        .buttonStyle(FoldokiButtonStyle())
        .background(WindowConfigurator(doc: doc))
        .focusedSceneObject(doc)
        .navigationTitle(doc.isEmpty ? "Foldoki" : doc.displayName + (doc.isDirty ? " — modificato" : ""))
        .sheet(item: $doc.activeSheet) { kind in
            SheetHost(kind: kind, doc: doc)
        }
        .alert("Foldoki", isPresented: Binding(get: { doc.alertMessage != nil },
                                                set: { if !$0 { doc.alertMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(doc.alertMessage ?? "")
        }
        .overlay {
            if let b = doc.busy { BusyOverlay(text: b, onCancel: doc.busyCancel) }
        }
        .onAppear {
            DocumentStore.shared.trackOpen(doc)
            handleQueuedOpens()
            if WebAssistantModel.shared.targetDoc == nil { WebAssistantModel.shared.targetDoc = doc }
        }
        .onReceive(DocumentStore.shared.openRequests) { _ in handleQueuedOpens() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            doc.checkWebImport()
        }
        .preferredColorScheme(.dark)
    }

    private func handleQueuedOpens() {
        while let url = DocumentStore.shared.popQueued() {
            WindowRouter.open(url, into: doc, openWindow: openWindow)
        }
    }
}

struct BusyOverlay: View {
    let text: String
    var onCancel: (() -> Void)? = nil
    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView().controlSize(.large)
                Text(text).font(.headline).monospacedDigit()
                if let onCancel { Button("Annulla", action: onCancel) }
            }
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

struct WelcomeView: View {
    @ObservedObject var doc: EditorDocument
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 10) {
                if let logo = NSImage(named: "AppIcon") ?? Bundle.main.image(forResource: "AppIcon") {
                    Image(nsImage: logo).resizable().frame(width: 150, height: 150)
                }
                Text("Foldoki").font(.system(size: 54, weight: .heavy, design: .rounded))
                Text("IMAGE EDITOR").font(.title3.weight(.semibold)).tracking(4).foregroundStyle(.orange)
                Text("Fotoritocco essenziale con intelligenza artificiale")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 18) {
                bigButton("Nuovo documento", "doc.badge.plus") { doc.activeSheet = .newDocument }
                bigButton("Apri…", "folder") { WindowRouter.openPanel(current: doc, openWindow: openWindow) }
                bigButton("Dagli appunti", "doc.on.clipboard") { doc.paste() }
                bigButton("Genera con AI", "sparkles") {
                    doc.newDocument(width: 1024, height: 1024, dpi: 72, background: .white)
                    doc.sideTab = .ai
                }
            }
            Text("Puoi anche trascinare qui un'immagine o un file .smgphoto")
                .font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: NSColor(calibratedWhite: 0.12, alpha: 1)))
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            loadDropped(providers)
            return true
        }
    }

    private func bigButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 34))
                Text(title).font(.headline)
            }
            .frame(width: 160, height: 130)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .hoverHand(corner: 14)
    }

    private func loadDropped(_ providers: [NSItemProvider]) {
        for p in providers {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    WindowRouter.open(url, into: doc, openWindow: openWindow)
                }
            }
        }
    }
}

struct EditorView: View {
    @ObservedObject var doc: EditorDocument

    var body: some View {
        VStack(spacing: 0) {
            OptionsBar(doc: doc)
                .frame(height: 42)
                .background(Color(nsColor: NSColor(calibratedWhite: 0.17, alpha: 1)))
            Divider()
            HStack(spacing: 0) {
                ToolPalette(doc: doc)
                    .frame(width: 54)
                    .background(Color(nsColor: NSColor(calibratedWhite: 0.17, alpha: 1)))
                Divider()
                CanvasRepresentable(doc: doc)
                    .clipped()
                    .onDrop(of: [.fileURL, .image], isTargeted: nil) { providers in
                        importDropped(providers)
                        return true
                    }
                Divider()
                SidePanel(doc: doc)
                    .frame(width: 320)
                    .background(Color(nsColor: NSColor(calibratedWhite: 0.17, alpha: 1)))
            }
            Divider()
            StatusBar(doc: doc, status: doc.status)
                .frame(height: 24)
                .background(Color(nsColor: NSColor(calibratedWhite: 0.15, alpha: 1)))
        }
    }

    private func importDropped(_ providers: [NSItemProvider]) {
        for p in providers where !p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data else { return }
                Task { @MainActor in
                    guard let img = IU.loadImage(data: data) else { return }
                    doc.checkpoint("Trascina immagine")
                    doc.addImageLayer(img, name: "Immagine trascinata", fitToCanvas: true)
                }
            }
        }
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    guard let img = IU.loadImage(url: url) else { return }
                    doc.checkpoint("Importa immagine")
                    doc.addImageLayer(img, name: url.deletingPathExtension().lastPathComponent, fitToCanvas: true)
                }
            }
        }
    }
}

struct StatusBar: View {
    @ObservedObject var doc: EditorDocument
    @ObservedObject var status: StatusInfo

    var body: some View {
        HStack(spacing: 18) {
            Text("\(Int(doc.canvasSize.width)) × \(Int(doc.canvasSize.height)) px · \(Int(doc.dpi)) dpi")
            Text("Zoom \(Int((status.zoom * 100).rounded()))%")
            if let p = status.cursor {
                Text("X \(Int(p.x))  Y \(Int(doc.canvasSize.height - p.y))").monospacedDigit()
            }
            if let s = doc.selection {
                Text("Selezione \(Int(s.bounds.width)) × \(Int(s.bounds.height))")
            }
            Spacer()
            Text(doc.tool.title)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
    }
}

struct ToolPalette: View {
    @ObservedObject var doc: EditorDocument

    var body: some View {
        VStack(spacing: 3) {
            ForEach(Tool.allCases) { t in
                Button { doc.tool = t } label: {
                    Image(systemName: t.icon)
                        .font(.system(size: 15))
                        .frame(width: 36, height: 30)
                        .background(doc.tool == t ? Color.accentColor.opacity(0.45) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverHand()
                .help("\(t.title) (\(String(t.shortcut).uppercased()))")
                if t.groupEnd { Divider().frame(width: 30).padding(.vertical, 3) }
            }
            Spacer()
            ColorSwatches(doc: doc)
        }
        .padding(.vertical, 8)
    }
}

struct ColorSwatches: View {
    @ObservedObject var doc: EditorDocument

    var body: some View {
        VStack(spacing: 6) {
            ColorPicker("", selection: Binding(get: { doc.fgColor.color },
                                               set: { doc.fgColor = RGBAColor(color: $0) }),
                        supportsOpacity: false)
                .labelsHidden()
                .help("Colore di primo piano")
            ColorPicker("", selection: Binding(get: { doc.bgColor.color },
                                               set: { doc.bgColor = RGBAColor(color: $0) }),
                        supportsOpacity: false)
                .labelsHidden()
                .help("Colore di sfondo")
            HStack(spacing: 2) {
                Button { doc.swapColors() } label: { Image(systemName: "arrow.left.arrow.right") }
                    .help("Scambia colori (X)")
                Button { doc.resetColors() } label: { Image(systemName: "circle.lefthalf.filled") }
                    .help("Bianco e nero (D)")
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
        }
        .padding(.bottom, 6)
    }
}
