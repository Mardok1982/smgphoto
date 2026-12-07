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

// MARK: - Effetti di livello

struct EffectsPanel: View {
    @ObservedObject var doc: EditorDocument

    var body: some View {
        if let layer = doc.activeLayer {
            VStack(alignment: .leading, spacing: 10) {
                Text("Effetti · \(layer.name)").font(.headline).lineLimit(1)

                GroupBox {
                    VStack(spacing: 4) {
                        header("Ombra esterna", \.shadow.enabled, \.shadow.color)
                        if layer.effects.shadow.enabled {
                            slider("Opacità", \.shadow.opacity, 0...1)
                            slider("Angolo", \.shadow.angle, 0...360)
                            slider("Distanza", \.shadow.distance, 0...200)
                            slider("Morbidezza", \.shadow.blur, 0...150)
                        }
                    }
                }
                GroupBox {
                    VStack(spacing: 4) {
                        header("Traccia (contorno)", \.stroke.enabled, \.stroke.color)
                        if layer.effects.stroke.enabled {
                            slider("Spessore", \.stroke.size, 1...60)
                            slider("Opacità", \.stroke.opacity, 0...1)
                        }
                    }
                }
                GroupBox {
                    VStack(spacing: 4) {
                        header("Bagliore esterno", \.glow.enabled, \.glow.color)
                        if layer.effects.glow.enabled {
                            slider("Dimensione", \.glow.size, 1...150)
                            slider("Opacità", \.glow.opacity, 0...1)
                        }
                    }
                }
                Text("Gli effetti seguono la forma del livello (le parti trasparenti restano fuori).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text("Nessun livello selezionato").foregroundStyle(.secondary).padding()
        }
    }

    private func header(_ title: String, _ on: WritableKeyPath<LayerEffects, Bool>,
                        _ color: WritableKeyPath<LayerEffects, RGBAColor>) -> some View {
        HStack {
            Toggle(title, isOn: Binding(
                get: { doc.activeLayer?.effects[keyPath: on] ?? false },
                set: { v in doc.editActive(title) { $0.effects[keyPath: on] = v } }))
                .font(.callout.weight(.medium))
            Spacer()
            ColorPicker("", selection: Binding(
                get: { (doc.activeLayer?.effects[keyPath: color] ?? .black).color },
                set: { v in doc.editActive("Colore \(title)", coalesce: "fxc-\(title)") { $0.effects[keyPath: color] = RGBAColor(color: v) } }),
                        supportsOpacity: false)
                .labelsHidden()
        }
    }

    private func slider(_ title: String, _ kp: WritableKeyPath<LayerEffects, Double>, _ range: ClosedRange<Double>) -> some View {
        let b = Binding<Double>(
            get: { doc.activeLayer?.effects[keyPath: kp] ?? 0 },
            set: { v in doc.editActive("Effetto \(title)", coalesce: "fx-\(title)") { $0.effects[keyPath: kp] = v } })
        return LabeledSlider(title: title, value: b, range: range)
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
                    Text("In SMGPhoto ▸ Impostazioni premi «Continua con ChatGPT» (usa il tuo abbonamento) o inserisci le chiavi API. «Genera nel web» e la selezione del soggetto funzionano anche senza.")
                        .font(.caption)
                    SettingsLink { Text("Apri Impostazioni") }
                }
                .padding(10)
                .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
            }

            GroupBox("ChatGPT e Claude · il tuo abbonamento") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Si aprono dentro SMGPhoto: accedi una volta e usi il tuo abbonamento, anche per creare immagini. Quello che scarichi o copi dalla chat arriva qui come nuovo livello.")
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
                    Text("Gratis: si apre ChatGPT dentro SMGPhoto con il prompt già scritto. Quando l'immagine è pronta premi «Scarica» (o clic destro ▸ Copia immagine): arriva qui come nuovo livello. Il pulsante «Genera» invece usa le API (a pagamento).")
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
