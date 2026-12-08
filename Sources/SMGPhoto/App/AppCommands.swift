import SwiftUI
import AppKit

@MainActor
struct AppCommands: Commands {
    @FocusedObject var doc: EditorDocument?
    @Environment(\.openWindow) var openWindow

    private var noDoc: Bool { doc?.isEmpty ?? true }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Nuovo…") { WindowRouter.newDocument(current: doc, openWindow: openWindow) }
                .keyboardShortcut("n")
            Button("Apri…") { WindowRouter.openPanel(current: doc, openWindow: openWindow) }
                .keyboardShortcut("o")
            Button("Nuovo dagli appunti") { WindowRouter.pasteNew(current: doc, openWindow: openWindow) }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Divider()
            Button("Importa immagine come livello…") { doc?.importAsLayer() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(noDoc)
        }

        CommandGroup(replacing: .saveItem) {
            Button("Chiudi") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut("w")
            Button("Chiudi tutto") {
                for w in NSApp.windows where w.isVisible && w.tabbingIdentifier == "SMGPhotoDocument" { w.performClose(nil) }
            }
            .keyboardShortcut("w", modifiers: [.command, .option])
            Divider()
            Button("Salva") { doc?.save(as: false) }
                .keyboardShortcut("s")
                .disabled(noDoc)
            Button("Salva con nome…") { doc?.save(as: true) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(noDoc)
            Divider()
            Button("Esporta (PNG, JPEG, TIFF · RGB/CMYK)…") { doc?.activeSheet = .export }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(noDoc)
            Button("Declina per i social…") { doc?.activeSheet = .social }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(noDoc)
        }

        CommandGroup(replacing: .undoRedo) {
            Button(doc?.undoName.map { "Annulla \($0)" } ?? "Annulla") {
                if !TextFocus.send("undo:") { doc?.undo() }
            }
            .keyboardShortcut("z")
            Button("Ripeti") {
                if !TextFocus.send("redo:") { doc?.redo() }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .pasteboard) {
            Button("Taglia") { if !TextFocus.send("cut:") { doc?.copySelection(cut: true) } }
                .keyboardShortcut("x")
            Button("Copia") { if !TextFocus.send("copy:") { doc?.copySelection() } }
                .keyboardShortcut("c")
            Button("Incolla") { if !TextFocus.send("paste:") { doc?.paste() } }
                .keyboardShortcut("v")
            Divider()
            Button("Seleziona tutto") { if !TextFocus.send("selectAll:") { doc?.selectAll() } }
                .keyboardShortcut("a")
        }

        CommandMenu("Immagine") {
            Button("Dimensione immagine…") { doc?.activeSheet = .imageSize }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Button("Dimensione quadro…") { doc?.activeSheet = .canvasSize }
                .keyboardShortcut("c", modifiers: [.command, .option])
            Button("Upscaling…") { doc?.activeSheet = .upscale }
            Divider()
            Button("Ruota 90° in senso orario") { doc?.transformCanvas(.rotateCW) }
            Button("Ruota 90° in senso antiorario") { doc?.transformCanvas(.rotateCCW) }
            Button("Ruota 180°") { doc?.transformCanvas(.rotate180) }
            Button("Rifletti quadro orizzontalmente") { doc?.transformCanvas(.flipH) }
            Button("Rifletti quadro verticalmente") { doc?.transformCanvas(.flipV) }
            Divider()
            Button("Ritaglia alla selezione") { doc?.cropToSelection() }
            Button("Unisci tutti i livelli") { doc?.flatten() }
        }

        CommandMenu("Livello") {
            Button("Nuovo livello") { doc?.newEmptyLayer() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Duplica livello") { doc?.duplicateLayer() }
                .keyboardShortcut("j")
            Button("Elimina livello") { doc?.deleteLayer() }
            Divider()
            Button("Unisci sotto") { doc?.mergeDown() }
                .keyboardShortcut("e")
            Button("Porta su") { doc?.moveActiveLayer(up: true) }
                .keyboardShortcut("]")
            Button("Porta giù") { doc?.moveActiveLayer(up: false) }
                .keyboardShortcut("[")
            Divider()
            Button("Trasformazione libera") { doc?.tool = .move; doc?.transformMode = .free; doc?.transformActive = true }
                .keyboardShortcut("t")
            Button("Prospettiva") { doc?.tool = .move; doc?.transformMode = .perspective; doc?.transformActive = true }
            Button("Distorci") { doc?.tool = .move; doc?.transformMode = .distort; doc?.transformActive = true }
            Button("Trasforma con valori numerici…") { doc?.activeSheet = .transform }
                .keyboardShortcut("t", modifiers: [.command, .option])
            Menu("Allinea") {
                Button("A sinistra") { doc?.align(.left) }
                Button("Al centro (orizzontale)") { doc?.align(.hCenter) }
                Button("A destra") { doc?.align(.right) }
                Divider()
                Button("In alto") { doc?.align(.top) }
                Button("Al centro (verticale)") { doc?.align(.vCenter) }
                Button("In basso") { doc?.align(.bottom) }
                Divider()
                Button("Distribuisci in orizzontale") { doc?.distribute(horizontal: true) }
                Button("Distribuisci in verticale") { doc?.distribute(horizontal: false) }
            }
            Divider()
            Button("Aggiungi maschera (dalla selezione)") { doc?.addMaskFromSelection() }
            Button("Inverti maschera") { doc?.invertMask() }
            Button("Attiva/disattiva maschera") { doc?.toggleMaskEnabled() }
            Button("Applica maschera") { doc?.applyMask() }
            Button("Elimina maschera") { doc?.deleteMask() }
            Divider()
            Button("Rasterizza (testo o forma)") { doc?.rasterizeText() }
            Button("Applica regolazioni ed effetti ai pixel") { doc?.bakeAdjustments() }
        }

        CommandMenu("Selezione") {
            Button("Deseleziona") { doc?.deselect() }
                .keyboardShortcut("d")
            Button("Inverti selezione") { doc?.invertSelection() }
                .keyboardShortcut("i", modifiers: [.command, .shift, .option])
            Divider()
            Button("Seleziona soggetto (AI)") { doc?.selectSubject(at: nil, mode: .replace) }
                .keyboardShortcut("s", modifiers: [.command, .option])
            Button("Rimuovi sfondo (AI)") { doc?.removeBackground() }
            Divider()
            Button("Riempi con il colore di primo piano") { doc?.fillShortcut(background: false, preserveTransparency: false) }
                .keyboardShortcut(.delete, modifiers: [.option])
            Button("Riempi con il colore di sfondo") {
                if !TextFocus.send("deleteToBeginningOfLine:") { doc?.fillShortcut(background: true, preserveTransparency: false) }
            }
            .keyboardShortcut(.delete, modifiers: [.command])
            Button("Riempi l'oggetto con il colore di primo piano") { doc?.fillShortcut(background: false, preserveTransparency: true) }
                .keyboardShortcut(.delete, modifiers: [.option, .shift])
            Button("Riempi l'oggetto con il colore di sfondo") { doc?.fillShortcut(background: true, preserveTransparency: true) }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
            Button("Cancella contenuto selezionato") { doc?.clearSelectionContent() }
        }

        CommandMenu("AI") {
            Button("Apri ChatGPT (abbonamento)") {
                WebAssistantModel.shared.open(.chatGPT, for: doc)
                openWindow(id: "web-assistant")
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            Divider()
            Button("Genera immagine (ChatGPT)…") { doc?.sideTab = .ai }
            Button("Riempimento generativo (ChatGPT)…") { doc?.sideTab = .ai }
            Button("Upscaling AI…") { doc?.activeSheet = .upscale }
            Divider()
            Button("Seleziona soggetto") { doc?.selectSubject(at: nil, mode: .replace) }
            Button("Rimuovi sfondo") { doc?.removeBackground() }
            Divider()
            Button("Analizza immagine (ChatGPT)") { doc?.aiAnalyze() }
            Button("Auto-regolazione (ChatGPT)") { doc?.aiAutoAdjust() }
        }

        CommandGroup(before: .toolbar) {
            Button("Ingrandisci") { doc?.viewCommands.send(.zoomIn) }
                .keyboardShortcut("+")
            Button("Riduci") { doc?.viewCommands.send(.zoomOut) }
                .keyboardShortcut("-")
            Button("Adatta alla finestra") { doc?.viewCommands.send(.fit) }
                .keyboardShortcut("0")
            Button("Pixel reali (100%)") { doc?.viewCommands.send(.actual) }
                .keyboardShortcut("1")
            Divider()
        }
    }
}
