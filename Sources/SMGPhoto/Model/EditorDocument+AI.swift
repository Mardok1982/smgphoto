import Foundation
import AppKit
import CoreGraphics

enum ChatApp {
    case chatGPT, claude
    var url: URL {
        switch self {
        case .chatGPT: URL(string: "https://chatgpt.com/")!
        case .claude: URL(string: "https://claude.ai/new")!
        }
    }
}

/// Funzioni di intelligenza artificiale del documento.
extension EditorDocument {

    /// Formato supportato dalle API immagini di OpenAI più vicino alle proporzioni date.
    static func apiSize(for s: CGSize) -> (width: Int, height: Int, label: String) {
        let a = s.width / max(s.height, 1)
        if a > 1.25 { return (1536, 1024, "1536x1024") }
        if a < 0.8 { return (1024, 1536, "1024x1536") }
        return (1024, 1024, "1024x1024")
    }

    // MARK: Senza API (abbonamento ChatGPT / Claude)

    /// Copia l'immagine (o la selezione) negli appunti e apre ChatGPT o Claude nel browser.
    func handOff(to app: ChatApp) {
        guard let full = flattenedImage() else { return }
        var img = full
        if let sel = selection, let c = IU.crop(full, to: sel.bounds.integral) { img = c }
        let pb = NSPasteboard.general
        pb.clearContents()
        if let png = IU.png(img) { pb.setData(png, forType: .png) }
        pb.writeObjects([NSImage(cgImage: img, size: .zero)])
        NSWorkspace.shared.open(app.url)
    }

    /// Apre ChatGPT nel browser con il prompt già scritto (usa l'abbonamento, nessun costo API).
    /// Quando torni in SMGPhoto, l'immagine copiata da ChatGPT viene importata da sola come livello.
    func generateOnWeb(prompt: String, size: String) {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { alert("Scrivi cosa vuoi generare."); return }
        let format: String
        switch size {
        case "1536x1024": format = "orizzontale (3:2)"
        case "1024x1536": format = "verticale (2:3)"
        default: format = "quadrato (1:1)"
        }
        let full = "Crea un'immagine in formato \(format): \(p)"
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(full, forType: .string)
        webImportChangeCount = pb.changeCount
        awaitingWebImage = true
        var comps = URLComponents(string: "https://chatgpt.com/")!
        comps.queryItems = [URLQueryItem(name: "q", value: full)]
        NSWorkspace.shared.open(comps.url ?? ChatApp.chatGPT.url)
    }

    /// Prompt per ChatGPT con il formato richiesto.
    func webPrompt(_ prompt: String, size: String) -> String {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let format: String
        switch size {
        case "1536x1024": format = "orizzontale (3:2)"
        case "1024x1536": format = "verticale (2:3)"
        default: format = "quadrato (1:1)"
        }
        return p.isEmpty ? "" : "Crea un'immagine in formato \(format): \(p)"
    }

    /// Chiamata quando SMGPhoto torna in primo piano: se negli appunti c'è una nuova immagine, la importa.
    func checkWebImport() {
        guard awaitingWebImage else { return }
        let pb = NSPasteboard.general
        guard pb.changeCount != webImportChangeCount,
              let ns = NSImage(pasteboard: pb),
              let cg = ns.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let img = IU.normalize(cg) else { return }
        awaitingWebImage = false
        if isEmpty {
            loadImageDocument(img, name: "Immagine ChatGPT")
        } else {
            checkpoint("Immagine da ChatGPT")
            addImageLayer(img, name: "ChatGPT", fitToCanvas: true)
        }
    }

    // MARK: ChatGPT

    func aiGenerate(prompt: String, size: String, quality: String, transparent: Bool) {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { alert("Scrivi cosa vuoi generare."); return }
        busy = "ChatGPT sta creando l'immagine…"
        Task {
            defer { busy = nil }
            do {
                let img = try await OpenAIClient.generate(prompt: p, size: size, quality: quality, transparent: transparent)
                if isEmpty {
                    loadImageDocument(img, name: "Immagine AI")
                } else {
                    checkpoint("Genera immagine AI")
                    addImageLayer(img, name: "AI · " + String(p.prefix(24)), fitToCanvas: true)
                }
            } catch {
                alert(error.localizedDescription)
            }
        }
    }

    /// Riempimento generativo: l'area selezionata viene ridisegnata da ChatGPT su un nuovo livello con maschera.
    func aiGenerativeFill(prompt: String) {
        guard let sel = selection else { alert("Crea prima una selezione (rettangolo, lazo o soggetto)."); return }
        guard let full = flattenedImage() else { return }
        let b = sel.bounds
        let pad = max(max(b.width, b.height) * 0.35, 48)
        let region = b.insetBy(dx: -pad, dy: -pad).intersection(canvasRect).integral
        guard region.width >= 8, region.height >= 8 else { return }
        let api = Self.apiSize(for: region.size)
        guard let regionImg = IU.crop(full, to: region).flatMap({ IU.resampleCG($0, width: api.width, height: api.height) }),
              let regionMask = IU.crop(sel.mask, to: region).flatMap({ IU.resampleMask($0, width: api.width, height: api.height) }),
              let apiMask = IU.openAIEditMask(from: regionMask) else {
            alert("Impossibile preparare la selezione per l'AI.")
            return
        }
        let user = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalPrompt = user.isEmpty
            ? "Rimuovi completamente ciò che si trova nell'area da modificare e ricostruisci lo sfondo in modo naturale, coerente con il resto dell'immagine (stessa luce, prospettiva, colori e grana). Non modificare nulla fuori da quell'area."
            : "Nell'area da modificare inserisci: \(user). Integra il risultato in modo realistico con luce, prospettiva, colori e grana del resto dell'immagine. Non modificare nulla fuori da quell'area."
        let selMask = sel.mask
        busy = user.isEmpty ? "ChatGPT sta rimuovendo l'oggetto…" : "ChatGPT sta riempiendo la selezione…"
        Task {
            defer { busy = nil }
            do {
                let out = try await OpenAIClient.edit(image: regionImg, mask: apiMask, prompt: finalPrompt,
                                                      size: api.label, quality: "high")
                guard let back = IU.resampleLanczos(out, width: Int(region.width), height: Int(region.height)) else { return }
                checkpoint("Riempimento generativo")
                var layer = Layer(name: user.isEmpty ? "Rimozione AI" : "AI · " + String(user.prefix(24)),
                                  image: back, offset: region.origin)
                layer.mask = IU.feather(selMask, radius: 1.5) ?? selMask
                addLayer(layer)
            } catch {
                alert(error.localizedDescription)
            }
        }
    }

    func upscale(factor: Double, method: UpscaleMethod, quality: LocalUpscaler.Quality = .high) {
        guard !isEmpty else { return }
        let newW = Int((canvasSize.width * factor).rounded())
        let newH = Int((canvasSize.height * factor).rounded())
        guard newW <= 30000, newH <= 30000 else { alert("Il risultato sarebbe troppo grande (massimo 30.000 px per lato)."); return }

        switch method {
        case .localAI:
            guard let full = flattenedImage() else { return }
            busy = "Upscaling AI sul Mac… 0%"
            let f = factor
            let dpiNow = dpi
            Task.detached(priority: .userInitiated) {
                do {
                    let big = try LocalUpscaler.upscale(full, factor: f, quality: quality) { p in
                        Task { @MainActor in self.busy = "Upscaling AI sul Mac… \(Int(p * 100))%" }
                    }
                    await MainActor.run {
                        self.busy = nil
                        self.resizeImage(width: big.width, height: big.height, dpi: dpiNow)
                        self.checkpoint("Upscaling AI")
                        let l = Layer(name: "Upscaling AI", image: big)
                        self.layers.append(l)
                        self.activeLayerID = l.id
                    }
                } catch {
                    await MainActor.run {
                        self.busy = nil
                        self.alert(error.localizedDescription)
                    }
                }
            }
        case .classic:
            resizeImage(width: newW, height: newH, dpi: dpi)
        case .ai:
            guard let full = flattenedImage() else { return }
            let api = Self.apiSize(for: canvasSize)
            guard let input = IU.resampleCG(full, width: api.width, height: api.height) else { return }
            let prompt = """
            Ricrea questa stessa immagine ad alta definizione: identica composizione, soggetti, colori e proporzioni. \
            Aumenta solo nitidezza e dettaglio fine (texture, capelli, tessuti, bordi), elimina rumore e artefatti \
            di compressione. Non aggiungere, togliere o spostare nulla.
            """
            busy = "ChatGPT sta migliorando i dettagli…"
            Task {
                defer { busy = nil }
                do {
                    let out = try await OpenAIClient.edit(image: input, mask: nil, prompt: prompt, size: api.label, quality: "high")
                    guard let big = IU.resampleLanczos(out, width: newW, height: newH) else { return }
                    resizeImage(width: newW, height: newH, dpi: dpi)
                    checkpoint("Upscaling AI")
                    var l = Layer(name: "Upscaling AI", image: big)
                    l.offset = .zero
                    layers.append(l)
                    activeLayerID = l.id
                } catch {
                    alert(error.localizedDescription)
                }
            }
        }
    }

    // MARK: Generazione sul Mac (senza internet)

    /// Stable Diffusion locale. Se `fromCurrent` usa l'immagine aperta come punto di partenza.
    func localGenerate(prompt: String, negative: String, steps: Int, guidance: Double,
                       fromCurrent: Bool, strength: Double, upscale: Bool, translate: Bool) {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { alert("Scrivi cosa vuoi generare."); return }
        guard let res = LocalGenerator.shared.resourceDir() else {
            alert("Prima scarica il modello di Stable Diffusion (pannello AI ▸ Genera sul Mac).")
            return
        }
        var start: CGImage?
        if fromCurrent, !isEmpty, let full = flattenedImage() {
            start = IU.resampleCG(IU.flattenOnWhite(full) ?? full, width: 512, height: 512)
        }
        let canTranslate = translate && (ChatGPTAccount.shared.isSignedIn || !AIConfig.claudeKey.isEmpty)
        let cancelFlag = CancelFlag()
        busyCancel = { cancelFlag.cancel() }
        busy = canTranslate ? "Traduco il prompt in inglese…" : "Preparo il modello…"
        Task {
            defer { busy = nil; busyCancel = nil }
            var englishPrompt = p
            if canTranslate {
                englishPrompt = (try? await ClaudeClient.send(
                    system: "Translate the user's image prompt into concise English for Stable Diffusion. Keep all visual details. Reply with the prompt only.",
                    text: p, maxTokens: 300)) ?? p
            }
            busy = "Generazione sul Mac… preparazione"
            let seed = UInt32.random(in: 1...UInt32.max)
            do {
                let img: CGImage = try await Task.detached(priority: .userInitiated) {
                    try LocalGenerator.generate(resources: res, prompt: englishPrompt, negative: negative, steps: steps,
                                                guidance: guidance, seed: seed, start: start, strength: strength) { step, total in
                        Task { @MainActor in self.busy = "Generazione sul Mac… passo \(min(step + 1, total)) di \(total)" }
                        return !cancelFlag.isCancelled
                    }
                }.value
                if cancelFlag.isCancelled { return }
                var result = img
                if upscale && LocalUpscaler.isAvailable {
                    busy = "Ingrandisco 2× con Real-ESRGAN…"
                    result = (try? await Task.detached { try LocalUpscaler.upscale(img, factor: 2, quality: .fast) { _ in } }.value) ?? img
                }
                placeGenerated(result, name: "Locale · " + String(p.prefix(24)), replacingCanvasShape: start != nil)
            } catch {
                if !cancelFlag.isCancelled { alert(error.localizedDescription) }
            }
        }
    }

    /// Image Playground di Apple (illustrazioni, animazione, schizzi).
    func playgroundGenerate(prompt: String, style: PlaygroundStyleChoice) {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { alert("Scrivi cosa vuoi generare."); return }
        busy = "Image Playground sta disegnando…"
        Task {
            defer { busy = nil }
            do {
                let img = try await PlaygroundGenerator.generate(prompt: p, style: style)
                guard let n = IU.normalize(img) else { return }
                placeGenerated(n, name: "Playground · " + String(p.prefix(24)), replacingCanvasShape: false)
            } catch {
                alert(error.localizedDescription)
            }
        }
    }

    /// Mette l'immagine generata in un nuovo documento o come nuovo livello.
    private func placeGenerated(_ img: CGImage, name: String, replacingCanvasShape: Bool) {
        if isEmpty {
            loadImageDocument(img, name: name)
            return
        }
        checkpoint("Immagine generata")
        if replacingCanvasShape {
            // Variante dell'immagine aperta: riportata alle proporzioni del documento.
            let fitted = IU.resampleLanczos(img, width: Int(canvasSize.width), height: Int(canvasSize.height)) ?? img
            addImageLayer(fitted, name: name, fitToCanvas: false)
        } else {
            addImageLayer(img, name: name, fitToCanvas: true)
        }
    }

    // MARK: Claude

    func claudeImprovePrompt(_ text: String, forFill: Bool) async -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { alert("Scrivi prima un'idea, anche breve."); return nil }
        busy = "\(AIConfig.assistantName) sta migliorando il prompt…"
        defer { busy = nil }
        do {
            return try await ClaudeClient.improvePrompt(t, forFill: forFill)
        } catch {
            alert(error.localizedDescription)
            return nil
        }
    }

    func claudeAnalyze() {
        guard let img = flattenedImage() else { return }
        busy = "\(AIConfig.assistantName) sta analizzando l'immagine…"
        Task {
            defer { busy = nil }
            do {
                claudeOutput = try await ClaudeClient.analyze(img)
                sideTab = .ai
            } catch {
                alert(error.localizedDescription)
            }
        }
    }

    func claudeAutoAdjust() {
        guard let l = requireActive() else { return }
        var tmp = l
        tmp.adjust = AdjustmentSettings()
        tmp.effects = LayerEffects()
        let rect = l.frame.intersection(canvasRect)
        guard rect.width >= 1, let img = IU.render(Compositor.rendered(tmp, includeOpacity: false), rect: rect) else { return }
        let id = l.id
        busy = "\(AIConfig.assistantName) sta regolando la foto…"
        Task {
            defer { busy = nil }
            do {
                let current = layers.first { $0.id == id }?.adjust ?? AdjustmentSettings()
                let s = try await ClaudeClient.autoAdjust(img, current: current)
                checkpoint("Auto-regolazione AI")
                update(id) { $0.adjust = s }
                sideTab = .adjust
            } catch {
                alert(error.localizedDescription)
            }
        }
    }
}

/// Segnale di annullamento condiviso tra interfaccia e generazione in background.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func cancel() { lock.lock(); flag = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}
