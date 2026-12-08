import SwiftUI

struct SidePanel: View {
    @ObservedObject var doc: EditorDocument

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $doc.sideTab) {
                ForEach(SideTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)
            ScrollView {
                Group {
                    switch doc.sideTab {
                    case .adjust: AdjustPanel(doc: doc)
                    case .effects: EffectsPanel(doc: doc)
                    case .ai: AIPanel(doc: doc)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
            .frame(maxHeight: .infinity)
            Divider()
            LayersPanel(doc: doc)
                .frame(height: 300)
        }
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var neutral: Double? = nil

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption)
                .frame(width: 92, alignment: .leading)
                .onTapGesture(count: 2) { if let n = neutral { value = n } }
                .help(neutral != nil ? "Doppio clic per azzerare" : "")
            Slider(value: $value, in: range)
                .controlSize(.mini)
            Text(String(format: abs(range.upperBound) >= 10 ? "%.0f" : "%.2f", value))
                .font(.caption2).monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }
}

// MARK: - Regolazioni

struct AdjustPanel: View {
    @ObservedObject var doc: EditorDocument

    var body: some View {
        if let layer = doc.activeLayer {
            VStack(alignment: .leading, spacing: 10) {
                Text("Regolazioni · \(layer.name)").font(.headline).lineLimit(1)
                Text("Non distruttive: puoi cambiarle o azzerarle quando vuoi.")
                    .font(.caption).foregroundStyle(.secondary)

                GroupBox("Luce") {
                    VStack(spacing: 4) {
                        slider("Esposizione", \.exposure, -3...3, 0)
                        slider("Luminosità", \.brightness, -0.5...0.5, 0)
                        slider("Contrasto", \.contrast, 0.5...1.5, 1)
                        slider("Alte luci", \.highlights, -1...0, 0)
                        slider("Ombre", \.shadows, -1...1, 0)
                        slider("Gamma", \.gamma, 0.3...3, 1)
                    }
                }
                GroupBox("Colore") {
                    VStack(spacing: 4) {
                        slider("Saturazione", \.saturation, 0...2, 1)
                        slider("Vividezza", \.vibrance, -1...1, 0)
                        slider("Temperatura", \.temperature, -100...100, 0)
                        slider("Tinta", \.tint, -100...100, 0)
                        slider("Tonalità", \.hue, -180...180, 0)
                        slider("Seppia", \.sepia, 0...1, 0)
                        HStack {
                            toggle("Bianco e nero", \.grayscale)
                            toggle("Negativo", \.invert)
                        }
                    }
                }
                GroupBox("Dettaglio") {
                    VStack(spacing: 4) {
                        slider("Nitidezza", \.sharpen, 0...2, 0)
                        slider("Riduz. rumore", \.noiseReduction, 0...1, 0)
                        slider("Sfocatura", \.blur, 0...60, 0)
                        slider("Vignettatura", \.vignette, 0...2, 0)
                    }
                }
                HStack {
                    Button("Azzera") { doc.resetAdjustments() }
                    Spacer()
                    Button("Applica ai pixel") { doc.bakeAdjustments() }
                        .help("Rende definitive regolazioni ed effetti sul livello")
                }
                Button {
                    doc.claudeAutoAdjust()
                } label: {
                    Label("Auto-regolazione AI", systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            Text("Nessun livello selezionato").foregroundStyle(.secondary).padding()
        }
    }

    private func slider(_ title: String, _ kp: WritableKeyPath<AdjustmentSettings, Double>,
                        _ range: ClosedRange<Double>, _ neutral: Double) -> some View {
        let b = Binding<Double>(
            get: { doc.activeLayer?.adjust[keyPath: kp] ?? neutral },
            set: { v in doc.editActive("Regolazione \(title)", coalesce: "adj-\(title)") { $0.adjust[keyPath: kp] = v } })
        return LabeledSlider(title: title, value: b, range: range, neutral: neutral)
    }

    private func toggle(_ title: String, _ kp: WritableKeyPath<AdjustmentSettings, Bool>) -> some View {
        Toggle(title, isOn: Binding(
            get: { doc.activeLayer?.adjust[keyPath: kp] ?? false },
            set: { v in doc.editActive(title) { $0.adjust[keyPath: kp] = v } }))
            .font(.caption)
    }
}

// MARK: - Effetti di livello (stili come in Photoshop)

struct EffectsPanel: View {
    @ObservedObject var doc: EditorDocument
    @State private var open: Set<String> = []

    var body: some View {
        if let layer = doc.activeLayer {
            let fx = layer.effects
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Stili · \(layer.name)").font(.headline).lineLimit(1)
                    Spacer()
                    Menu("Predefiniti") {
                        Button("Testo con ombra") { preset { $0.dropShadow.enabled = true; $0.dropShadow.distance = 6; $0.dropShadow.size = 10 } }
                        Button("Neon") { preset {
                            $0.outerGlow.enabled = true; $0.outerGlow.color = RGBAColor(r: 0.2, g: 0.9, b: 1); $0.outerGlow.size = 30
                            $0.innerGlow.enabled = true; $0.innerGlow.color = .white; $0.innerGlow.size = 6 } }
                        Button("Rilievo") { preset { $0.bevel.enabled = true; $0.dropShadow.enabled = true; $0.dropShadow.opacity = 0.4 } }
                        Button("Adesivo") { preset {
                            $0.stroke.enabled = true; $0.stroke.size = 14; $0.stroke.color = .white
                            $0.dropShadow.enabled = true; $0.dropShadow.distance = 4; $0.dropShadow.size = 8; $0.dropShadow.opacity = 0.35 } }
                        Button("Oro") { preset {
                            $0.gradientOverlay.enabled = true
                            $0.gradientOverlay.color1 = RGBAColor(r: 0.55, g: 0.38, b: 0.08)
                            $0.gradientOverlay.color2 = RGBAColor(r: 1, g: 0.87, b: 0.45)
                            $0.bevel.enabled = true; $0.bevel.size = 6 } }
                        Divider()
                        Button("Rimuovi tutti gli stili") { preset { $0 = LayerEffects() } }
                    }
                    .controlSize(.small)
                    .fixedSize()
                }

                section("Ombra esterna", \.dropShadow.enabled, fx.dropShadow.enabled) {
                    colorRow(\.dropShadow.color); blendRow(\.dropShadow.blend)
                    slider("Opacità", \.dropShadow.opacity, 0...1)
                    slider("Angolo", \.dropShadow.angle, 0...360)
                    slider("Distanza", \.dropShadow.distance, 0...300)
                    slider("Estensione", \.dropShadow.spread, 0...1)
                    slider("Dimensione", \.dropShadow.size, 0...250)
                }
                section("Ombra interna", \.innerShadow.enabled, fx.innerShadow.enabled) {
                    colorRow(\.innerShadow.color); blendRow(\.innerShadow.blend)
                    slider("Opacità", \.innerShadow.opacity, 0...1)
                    slider("Angolo", \.innerShadow.angle, 0...360)
                    slider("Distanza", \.innerShadow.distance, 0...300)
                    slider("Contrazione", \.innerShadow.spread, 0...1)
                    slider("Dimensione", \.innerShadow.size, 0...250)
                }
                section("Bagliore esterno", \.outerGlow.enabled, fx.outerGlow.enabled) {
                    colorRow(\.outerGlow.color); blendRow(\.outerGlow.blend)
                    slider("Opacità", \.outerGlow.opacity, 0...1)
                    slider("Estensione", \.outerGlow.spread, 0...1)
                    slider("Dimensione", \.outerGlow.size, 0...250)
                }
                section("Bagliore interno", \.innerGlow.enabled, fx.innerGlow.enabled) {
                    colorRow(\.innerGlow.color); blendRow(\.innerGlow.blend)
                    slider("Opacità", \.innerGlow.opacity, 0...1)
                    slider("Contrazione", \.innerGlow.spread, 0...1)
                    slider("Dimensione", \.innerGlow.size, 0...250)
                }
                section("Smusso ed effetto rilievo", \.bevel.enabled, fx.bevel.enabled) {
                    slider("Profondità", \.bevel.depth, 0.1...5)
                    slider("Dimensione", \.bevel.size, 1...150)
                    slider("Ammorbidisci", \.bevel.soften, 0...16)
                    slider("Angolo luce", \.bevel.angle, 0...360)
                    Picker("Direzione", selection: binding(\.bevel.up, false)) {
                        Text("Su").tag(true); Text("Giù").tag(false)
                    }
                    .pickerStyle(.segmented).font(.caption)
                    colorRow(\.bevel.highlightColor, title: "Luci")
                    slider("Opacità luci", \.bevel.highlightOpacity, 0...1)
                    colorRow(\.bevel.shadowColor, title: "Ombre")
                    slider("Opacità ombre", \.bevel.shadowOpacity, 0...1)
                }
                section("Sovrapposizione colore", \.colorOverlay.enabled, fx.colorOverlay.enabled) {
                    colorRow(\.colorOverlay.color); blendRow(\.colorOverlay.blend)
                    slider("Opacità", \.colorOverlay.opacity, 0...1)
                }
                section("Sovrapposizione sfumatura", \.gradientOverlay.enabled, fx.gradientOverlay.enabled) {
                    colorRow(\.gradientOverlay.color1, title: "Inizio")
                    colorRow(\.gradientOverlay.color2, title: "Fine")
                    blendRow(\.gradientOverlay.blend)
                    slider("Opacità", \.gradientOverlay.opacity, 0...1)
                    slider("Angolo", \.gradientOverlay.angle, 0...360)
                    Toggle("Inverti", isOn: binding(\.gradientOverlay.reverse, false)).font(.caption)
                }
                section("Traccia", \.stroke.enabled, fx.stroke.enabled) {
                    colorRow(\.stroke.color); blendRow(\.stroke.blend)
                    Picker("Posizione", selection: binding(\.stroke.position, .outside)) {
                        ForEach(StrokePosition.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).font(.caption)
                    slider("Spessore", \.stroke.size, 1...100)
                    slider("Opacità", \.stroke.opacity, 0...1)
                }
                Text("Gli stili seguono la forma del livello e restano modificabili; «Applica ai pixel» nel pannello Regola li rende definitivi.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text("Nessun livello selezionato").foregroundStyle(.secondary).padding()
        }
    }

    private func preset(_ body: @escaping (inout LayerEffects) -> Void) {
        doc.editActive("Stile predefinito") { body(&$0.effects) }
    }

    private func binding<T>(_ kp: WritableKeyPath<LayerEffects, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { doc.activeLayer?.effects[keyPath: kp] ?? fallback },
                set: { v in doc.editActive("Stile livello", coalesce: "fx-\(kp.hashValue)") { $0.effects[keyPath: kp] = v } })
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, _ on: WritableKeyPath<LayerEffects, Bool>, _ enabled: Bool,
                                        @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Toggle("", isOn: binding(on, false)).labelsHidden().toggleStyle(.checkbox)
                Button {
                    if open.contains(title) { open.remove(title) } else { open.insert(title) }
                } label: {
                    HStack {
                        Text(title).font(.callout.weight(enabled ? .semibold : .regular))
                        Spacer()
                        Image(systemName: open.contains(title) ? "chevron.down" : "chevron.right").font(.caption)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if open.contains(title) {
                VStack(spacing: 4) { content() }
                    .padding(.leading, 22)
                    .padding(.bottom, 4)
            }
        }
        .padding(6)
        .background(Color.white.opacity(enabled ? 0.07 : 0.03), in: RoundedRectangle(cornerRadius: 6))
        .onChange(of: enabled) { _, on in if on { open.insert(title) } }
    }

    private func slider(_ title: String, _ kp: WritableKeyPath<LayerEffects, Double>, _ range: ClosedRange<Double>) -> some View {
        LabeledSlider(title: title, value: binding(kp, range.lowerBound), range: range)
    }

    private func colorRow(_ kp: WritableKeyPath<LayerEffects, RGBAColor>, title: String = "Colore") -> some View {
        HStack {
            Text(title).font(.caption).frame(width: 92, alignment: .leading)
            ColorPicker("", selection: Binding(get: { (doc.activeLayer?.effects[keyPath: kp] ?? .black).color },
                                               set: { v in doc.editActive("Colore stile", coalesce: "fxc-\(kp.hashValue)") { $0.effects[keyPath: kp] = RGBAColor(color: v) } }),
                        supportsOpacity: false)
                .labelsHidden()
            Spacer()
        }
    }

    private func blendRow(_ kp: WritableKeyPath<LayerEffects, LayerBlendMode>) -> some View {
        HStack {
            Text("Fusione").font(.caption).frame(width: 92, alignment: .leading)
            Picker("", selection: binding(kp, .normal)) {
                ForEach(LayerBlendMode.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .controlSize(.small)
        }
    }
}

// MARK: - Intelligenza artificiale

struct AIPanel: View {
    @ObservedObject var doc: EditorDocument
    @Environment(\.openWindow) private var openWindow
    @State private var genPrompt = ""
    @State private var genSize = "1024x1024"
    @State private var genQuality = "high"
    @State private var transparent = false
    @State private var fillPrompt = ""
    @State private var keysPresent = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !keysPresent {
                VStack(alignment: .leading, spacing: 6) {
                    Label("ChatGPT non collegato", systemImage: "key.fill").font(.headline)
                    Text("In Foldoki ▸ Impostazioni premi «Continua con ChatGPT» (usa il tuo abbonamento) o inserisci le chiavi API. «Genera nel web» e la selezione del soggetto funzionano anche senza.")
                        .font(.caption)
                    SettingsLink { Text("Apri Impostazioni") }
                }
                .padding(10)
                .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
            }

            GroupBox("ChatGPT e Claude · il tuo abbonamento") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Si aprono dentro Foldoki: accedi una volta e usi il tuo abbonamento, anche per creare immagini. Quello che scarichi o copi dalla chat arriva qui come nuovo livello.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button {
                            WebAssistantModel.shared.open(.chatGPT, for: doc)
                            openWindow(id: "web-assistant")
                        } label: { Label("Apri ChatGPT", systemImage: "bubble.left.and.text.bubble.right") }
                        Button {
                            WebAssistantModel.shared.open(.claude, for: doc)
                            openWindow(id: "web-assistant")
                        } label: { Label("Apri Claude", systemImage: "bubble.left.and.text.bubble.right") }
                    }
                    Button("Invia l'immagine alla chat") {
                        WebAssistantModel.shared.open(WebAssistantModel.shared.service, for: doc)
                        WebAssistantModel.shared.copyDocumentImage()
                        openWindow(id: "web-assistant")
                    }
                }
                .controlSize(.small)
            }

            LocalGenerationBox(doc: doc, prompt: $genPrompt)

            GroupBox("Genera immagine · ChatGPT") {
                VStack(alignment: .leading, spacing: 6) {
                    TextEditor(text: $genPrompt)
                        .font(.callout)
                        .frame(height: 72)
                        .scrollContentBackground(.hidden)
                        .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
                    Picker("Formato", selection: $genSize) {
                        Text("Quadrato 1024×1024").tag("1024x1024")
                        Text("Orizzontale 1536×1024").tag("1536x1024")
                        Text("Verticale 1024×1536").tag("1024x1536")
                    }
                    Picker("Qualità", selection: $genQuality) {
                        Text("Bassa (veloce)").tag("low")
                        Text("Media").tag("medium")
                        Text("Alta").tag("high")
                    }
                    Toggle("Sfondo trasparente", isOn: $transparent)
                    HStack {
                        Button {
                            Task { if let p = await doc.claudeImprovePrompt(genPrompt, forFill: false) { genPrompt = p } }
                        } label: { Label("Migliora prompt", systemImage: "wand.and.stars") }
                        Spacer()
                        Button("Genera") {
                            doc.aiGenerate(prompt: genPrompt, size: genSize, quality: genQuality, transparent: transparent)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Divider()
                    Button {
                        WebAssistantModel.shared.open(.chatGPT, prompt: doc.webPrompt(genPrompt, size: genSize), for: doc)
                        openWindow(id: "web-assistant")
                    } label: {
                        Label("Genera con il tuo abbonamento ChatGPT", systemImage: "sparkles.rectangle.stack")
                            .frame(maxWidth: .infinity)
                    }
                    Text("Gratis: si apre ChatGPT dentro Foldoki con il prompt già scritto. Quando l'immagine è pronta premi «Scarica» (o clic destro ▸ Copia immagine): arriva qui come nuovo livello. Il pulsante «Genera» invece usa le API (a pagamento).")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .controlSize(.small)
            }

            GroupBox("Riempimento generativo · ChatGPT") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(doc.selection == nil
                         ? "Prima seleziona un'area (rettangolo, lazo o soggetto)."
                         : "Descrivi cosa mettere nella selezione. Lascia vuoto per rimuovere l'oggetto.")
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("es. un vaso di fiori rossi", text: $fillPrompt, axis: .vertical)
                        .lineLimit(2...4)
                    HStack {
                        Button {
                            Task { if let p = await doc.claudeImprovePrompt(fillPrompt, forFill: true) { fillPrompt = p } }
                        } label: { Label("Migliora", systemImage: "wand.and.stars") }
                            .disabled(fillPrompt.isEmpty)
                        Spacer()
                        Button(fillPrompt.isEmpty ? "Rimuovi oggetto" : "Riempi selezione") {
                            doc.aiGenerativeFill(prompt: fillPrompt)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(doc.selection == nil)
                    }
                }
                .controlSize(.small)
            }

            GroupBox("Selezione intelligente · Apple Vision") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button("Seleziona soggetto") { doc.selectSubject(at: nil, mode: .replace) }
                        Button("Rimuovi sfondo") { doc.removeBackground() }
                    }
                    Text("Con lo strumento Soggetto (W) fai clic su un oggetto per selezionare solo quello. Funziona sul Mac, senza internet.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .controlSize(.small)
            }

            GroupBox("Formati social") {
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        doc.activeSheet = .social
                    } label: {
                        Label("Declina per i social…", systemImage: "square.grid.3x3.square")
                    }
                    Text("Crea in un colpo le versioni per Instagram, Facebook, X, LinkedIn, YouTube, TikTok, Pinterest… con il soggetto sempre al centro.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .controlSize(.small)
            }

            GroupBox("Upscaling") {
                VStack(alignment: .leading, spacing: 6) {
                    Button("Aumenta risoluzione…") { doc.activeSheet = .upscale }
                    Text("Classico sul Mac oppure con ricostruzione dei dettagli tramite ChatGPT.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .controlSize(.small)
            }

            GroupBox("Assistente · \(AIConfig.assistantName)") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button("Analizza immagine") { doc.claudeAnalyze() }
                        Button("Auto-regolazione") { doc.claudeAutoAdjust() }
                    }
                    if !doc.claudeOutput.isEmpty {
                        Text(doc.claudeOutput)
                            .font(.callout)
                            .textSelection(.enabled)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
                        Button("Cancella risposta") { doc.claudeOutput = "" }
                    }
                }
                .controlSize(.small)
            }
        }
        .onAppear { keysPresent = !AIConfig.openAIKey.isEmpty || !AIConfig.claudeKey.isEmpty || ChatGPTAccount.shared.isSignedIn }
    }
}

/// Generazione sul Mac: Stable Diffusion (foto) e Image Playground (illustrazioni).
struct LocalGenerationBox: View {
    @ObservedObject var doc: EditorDocument
    @Binding var prompt: String
    @ObservedObject private var local = LocalGenerator.shared
    @AppStorage("localEngine") private var engine = "sd"
    @AppStorage("localSteps") private var steps = 25.0
    @AppStorage("localGuidance") private var guidance = 7.5
    @AppStorage("localUpscale") private var upscale = true
    @AppStorage("localTranslate") private var translate = true
    @State private var negative = "blurry, low quality, deformed, watermark, text"
    @State private var fromCurrent = false
    @State private var strength = 0.6
    @State private var style: PlaygroundStyleChoice = .illustration

    var body: some View {
        GroupBox("Genera sul Mac · gratis, senza internet") {
            VStack(alignment: .leading, spacing: 6) {
                Picker("", selection: $engine) {
                    Text("Foto (Stable Diffusion)").tag("sd")
                    Text("Illustrazioni (Apple)").tag("apple")
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                TextEditor(text: $prompt)
                    .font(.callout)
                    .frame(height: 60)
                    .scrollContentBackground(.hidden)
                    .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))

                if engine == "sd" { sdControls } else { appleControls }
            }
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private var sdControls: some View {
        switch local.state {
        case .notInstalled, .failed:
            if case .failed(let msg) = local.state {
                Text(msg).font(.caption).foregroundStyle(.red)
            }
            Text("Serve il modello Stable Diffusion 1.5 ottimizzato da Apple: \(LocalGenerator.downloadSizeLabel), si scarica una sola volta.")
                .font(.caption).foregroundStyle(.secondary)
            Button {
                local.download()
            } label: { Label("Scarica il modello (\(LocalGenerator.downloadSizeLabel))", systemImage: "arrow.down.circle") }
            Link("Licenza del modello (CreativeML Open RAIL-M)", destination: LocalGenerator.licenseURL).font(.caption)
        case .downloading(let f):
            ProgressView(value: f) { Text("Download del modello… \(Int(f * 100))%").font(.caption) }
            Button("Annulla download") { local.cancelDownload() }
        case .installing:
            ProgressView { Text("Installazione del modello…").font(.caption) }
        case .ready:
            TextField("Da evitare (in inglese)", text: $negative)
            LabeledSlider(title: "Passi", value: $steps, range: 10...50)
            LabeledSlider(title: "Fedeltà al prompt", value: $guidance, range: 3...15)
            Toggle("Parti dall'immagine aperta", isOn: $fromCurrent).disabled(doc.isEmpty)
            if fromCurrent {
                LabeledSlider(title: "Quanto cambiarla", value: $strength, range: 0.15...0.9)
            }
            Toggle("Ingrandisci 2× (Real-ESRGAN) → 1024 px", isOn: $upscale)
            Toggle("Traduci il prompt in inglese (con ChatGPT o Claude)", isOn: $translate)
            HStack {
                Text("Circa 30–60 secondi su chip Apple").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button("Genera") {
                    doc.localGenerate(prompt: prompt, negative: negative, steps: Int(steps), guidance: guidance,
                                      fromCurrent: fromCurrent, strength: strength, upscale: upscale, translate: translate)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder
    private var appleControls: some View {
        Picker("Stile", selection: $style) {
            ForEach(PlaygroundStyleChoice.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        Text(PlaygroundGenerator.isSupportedOS
             ? "Usa Apple Intelligence (deve essere attivo nelle Impostazioni di Sistema). Niente download."
             : "Richiede macOS 15.4 o successivo con Apple Intelligence.")
            .font(.caption).foregroundStyle(.secondary)
        HStack {
            Spacer()
            Button("Genera") { doc.playgroundGenerate(prompt: prompt, style: style) }
                .buttonStyle(.borderedProminent)
                .disabled(!PlaygroundGenerator.isSupportedOS)
        }
    }
}
