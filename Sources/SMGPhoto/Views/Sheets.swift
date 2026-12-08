import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct SheetHost: View {
    let kind: SheetKind
    @ObservedObject var doc: EditorDocument

    var body: some View {
        switch kind {
        case .newDocument: NewDocumentSheet(doc: doc)
        case .imageSize: ImageSizeSheet(doc: doc)
        case .canvasSize: CanvasSizeSheet(doc: doc)
        case .export: ExportSheet(doc: doc)
        case .transform: TransformSheet(doc: doc)
        case .upscale: UpscaleSheet(doc: doc)
        case .social: SocialSheet(doc: doc)
        }
    }
}

private struct SheetFrame<Content: View>: View {
    let title: String
    let confirm: String
    var confirmDisabled = false
    let onConfirm: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.title2.weight(.semibold)).padding([.top, .horizontal], 20)
            Form { content }
                .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Annulla") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(confirm) { onConfirm(); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(confirmDisabled)
            }
            .padding(16)
        }
        .frame(width: 480)
        .buttonStyle(FoldokiButtonStyle())
    }
}

// MARK: Nuovo documento

struct NewDocumentSheet: View {
    @ObservedObject var doc: EditorDocument
    @State private var width = 1920
    @State private var height = 1080
    @State private var dpi = 72.0
    @State private var background = "white"

    private struct Preset: Identifiable {
        let name: String; let w: Int; let h: Int; let dpi: Double
        var id: String { name }
    }

    private let presets: [Preset] = [
        Preset(name: "Full HD 1920 × 1080", w: 1920, h: 1080, dpi: 72),
        Preset(name: "4K 3840 × 2160", w: 3840, h: 2160, dpi: 72),
        Preset(name: "Post quadrato 1080 × 1080", w: 1080, h: 1080, dpi: 72),
        Preset(name: "Post verticale 1080 × 1350", w: 1080, h: 1350, dpi: 72),
        Preset(name: "Storia 1080 × 1920", w: 1080, h: 1920, dpi: 72),
        Preset(name: "A4 verticale · 300 dpi", w: 2480, h: 3508, dpi: 300),
        Preset(name: "A4 orizzontale · 300 dpi", w: 3508, h: 2480, dpi: 300),
        Preset(name: "A3 verticale · 300 dpi", w: 3508, h: 4961, dpi: 300),
        Preset(name: "Biglietto da visita 85 × 55 mm · 300 dpi", w: 1004, h: 650, dpi: 300),
        Preset(name: "Volantino A5 · 300 dpi", w: 1748, h: 2480, dpi: 300)
    ]

    var body: some View {
        SheetFrame(title: "Nuovo documento", confirm: "Crea",
                   confirmDisabled: width < 1 || height < 1 || width > 30000 || height > 30000,
                   onConfirm: create) {
            Menu("Formati predefiniti") {
                ForEach(presets) { p in
                    Button(p.name) { width = p.w; height = p.h; dpi = p.dpi }
                }
            }
            TextField("Larghezza (px)", value: $width, format: .number)
            TextField("Altezza (px)", value: $height, format: .number)
            TextField("Risoluzione (dpi)", value: $dpi, format: .number)
            Picker("Sfondo", selection: $background) {
                Text("Bianco").tag("white")
                Text("Nero").tag("black")
                Text("Trasparente").tag("clear")
                Text("Colore di sfondo").tag("bg")
            }
            Text(printSize).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var printSize: String {
        guard dpi > 0 else { return "" }
        let wcm = Double(width) / dpi * 2.54, hcm = Double(height) / dpi * 2.54
        return String(format: "Formato di stampa: %.1f × %.1f cm a %.0f dpi", wcm, hcm, dpi)
    }

    private func create() {
        let bg: RGBAColor?
        switch background {
        case "black": bg = .black
        case "clear": bg = nil
        case "bg": bg = doc.bgColor
        default: bg = .white
        }
        doc.newDocument(width: width, height: height, dpi: max(1, dpi), background: bg)
    }
}

// MARK: Dimensione immagine

struct ImageSizeSheet: View {
    @ObservedObject var doc: EditorDocument
    @State private var width = 0
    @State private var height = 0
    @State private var dpi = 72.0
    @State private var linked = true

    var body: some View {
        SheetFrame(title: "Dimensione immagine", confirm: "Applica", confirmDisabled: width < 1 || height < 1,
                   onConfirm: { doc.resizeImage(width: width, height: height, dpi: max(1, dpi)) }) {
            Toggle("Mantieni proporzioni", isOn: $linked)
            TextField("Larghezza (px)", value: Binding(get: { width }, set: { v in
                width = v
                if linked, doc.canvasSize.width > 0 { height = Int((Double(v) * doc.canvasSize.height / doc.canvasSize.width).rounded()) }
            }), format: .number)
            TextField("Altezza (px)", value: Binding(get: { height }, set: { v in
                height = v
                if linked, doc.canvasSize.height > 0 { width = Int((Double(v) * doc.canvasSize.width / doc.canvasSize.height).rounded()) }
            }), format: .number)
            TextField("Risoluzione (dpi)", value: $dpi, format: .number)
            HStack {
                ForEach([25, 50, 200, 400], id: \.self) { p in
                    Button("\(p)%") {
                        width = Int((doc.canvasSize.width * Double(p) / 100).rounded())
                        height = Int((doc.canvasSize.height * Double(p) / 100).rounded())
                    }
                }
            }
            Text("Ricampionamento Lanczos su tutti i livelli. Per ingrandire molto prova Immagine ▸ Upscaling.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            width = Int(doc.canvasSize.width); height = Int(doc.canvasSize.height); dpi = doc.dpi
        }
    }
}

// MARK: Dimensione quadro

struct CanvasSizeSheet: View {
    @ObservedObject var doc: EditorDocument
    @State private var width = 0
    @State private var height = 0

    var body: some View {
        SheetFrame(title: "Dimensione quadro", confirm: "Applica", confirmDisabled: width < 1 || height < 1,
                   onConfirm: { doc.resizeCanvas(width: width, height: height) }) {
            TextField("Larghezza (px)", value: $width, format: .number)
            TextField("Altezza (px)", value: $height, format: .number)
            Text("Il contenuto resta centrato; i livelli non vengono ricampionati.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { width = Int(doc.canvasSize.width); height = Int(doc.canvasSize.height) }
    }
}

// MARK: Trasforma livello

struct TransformSheet: View {
    @ObservedObject var doc: EditorDocument
    @State private var scaleX = 100.0
    @State private var scaleY = 100.0
    @State private var linked = true
    @State private var rotation = 0.0
    @State private var flipH = false
    @State private var flipV = false

    var body: some View {
        SheetFrame(title: "Trasforma livello", confirm: "Applica", onConfirm: {
            doc.transformLayer(scaleX: scaleX / 100, scaleY: scaleY / 100, rotation: rotation, flipH: flipH, flipV: flipV)
        }) {
            Toggle("Scala proporzionale", isOn: $linked)
            TextField("Larghezza (%)", value: Binding(get: { scaleX }, set: { scaleX = $0; if linked { scaleY = $0 } }), format: .number)
            TextField("Altezza (%)", value: Binding(get: { scaleY }, set: { scaleY = $0; if linked { scaleX = $0 } }), format: .number)
            HStack {
                Text("Rotazione")
                Slider(value: $rotation, in: -180...180)
                TextField("", value: $rotation, format: .number).frame(width: 60)
                Text("°")
            }
            Toggle("Rifletti orizzontalmente", isOn: $flipH)
            Toggle("Rifletti verticalmente", isOn: $flipV)
            if doc.activeLayer?.kind == .text {
                Text("Il livello di testo verrà rasterizzato.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: Upscaling

struct UpscaleSheet: View {
    @ObservedObject var doc: EditorDocument
    @State private var factor = 2.0
    @State private var method: UpscaleMethod = LocalUpscaler.isAvailable ? .localAI : .classic
    @State private var quality: LocalUpscaler.Quality = .high

    var body: some View {
        SheetFrame(title: "Upscaling", confirm: "Aumenta risoluzione",
                   onConfirm: { doc.upscale(factor: factor, method: method, quality: quality) }) {
            Picker("Fattore", selection: $factor) {
                Text("1,5×").tag(1.5)
                Text("2×").tag(2.0)
                Text("3×").tag(3.0)
                Text("4×").tag(4.0)
            }
            .pickerStyle(.segmented)
            Picker("Metodo", selection: $method) {
                ForEach(UpscaleMethod.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            if method == .localAI {
                Picker("Modello", selection: $quality) {
                    ForEach(LocalUpscaler.Quality.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if !LocalUpscaler.isAvailable {
                    Text("Modello non trovato: funziona nell'app compilata, non avviando da Xcode.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Text(String(format: "Risultato: %d × %d px",
                        Int(doc.canvasSize.width * factor), Int(doc.canvasSize.height * factor)))
            Text(method == .localAI
                 ? "Real-ESRGAN ricostruisce i dettagli direttamente sul Mac, senza internet e senza costi. Il risultato va su un nuovo livello sopra l'originale (ingrandito). Su immagini grandi può richiedere qualche minuto."
                 : method == .classic
                 ? "Ingrandisce tutti i livelli con il filtro Lanczos, sul Mac. Fedele all'originale, ma non inventa dettagli."
                 : "ChatGPT ridisegna l'immagine con più dettagli, poi viene portata alla dimensione finale e messa su un nuovo livello sopra l'originale. Rende meglio su immagini fino a ~1500 px; può cambiare piccoli particolari.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: Esporta

struct ExportSheet: View {
    @ObservedObject var doc: EditorDocument
    @State private var options = ExportOptions()
    @State private var profiles: [ColorProfileEntry] = []
    @State private var selectedProfileID = "generic"

    var body: some View {
        SheetFrame(title: "Esporta", confirm: "Esporta…", onConfirm: runExport) {
            Picker("Formato", selection: $options.format) {
                ForEach(ExportFormat.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: options.format) { _, f in
                if !f.supportsCMYK { options.colorMode = .rgb }
            }

            Picker("Colore", selection: $options.colorMode) {
                ForEach(ExportColorMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(!options.format.supportsCMYK)

            if options.colorMode == .rgb {
                Picker("Profilo RGB", selection: $options.rgbProfile) {
                    ForEach(RGBProfile.allCases) { Text($0.title).tag($0) }
                }
            } else {
                Picker("Profilo CMYK", selection: $selectedProfileID) {
                    Text("CMYK generico (macOS)").tag("generic")
                    ForEach(profiles) { Text($0.name).tag($0.id) }
                }
                Button("Carica profilo ICC…") { pickProfile() }
                Text("Per la stampa chiedi alla tipografia il profilo da usare (es. Coated FOGRA39 / ISO Coated v2) e caricalo qui.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Picker("Intento di rendering", selection: $options.intent) {
                ForEach(RenderIntent.allCases) { Text($0.title).tag($0) }
            }

            if options.format == .jpeg {
                HStack {
                    Text("Qualità")
                    Slider(value: $options.quality, in: 0.4...1)
                    Text("\(Int(options.quality * 100))").monospacedDigit().frame(width: 30)
                }
            }
            TextField("Risoluzione (dpi)", value: $options.dpi, format: .number)
            Text(summary).font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            options.dpi = doc.dpi
            profiles = ColorProfiles.installedCMYK()
        }
    }

    private var summary: String {
        var s = "\(Int(doc.canvasSize.width)) × \(Int(doc.canvasSize.height)) px, livelli uniti"
        if !options.format.supportsAlpha || options.colorMode == .cmyk { s += ", trasparenza su bianco" }
        return s + "."
    }

    private func pickProfile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "icc") ?? .data, UTType(filenameExtension: "icm") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let entry = ColorProfileEntry(name: url.deletingPathExtension().lastPathComponent, url: url)
        if !profiles.contains(entry) { profiles.insert(entry, at: 0) }
        selectedProfileID = entry.id
    }

    private func runExport() {
        var o = options
        o.cmykProfileURL = profiles.first { $0.id == selectedProfileID }?.url
        // Il pannello di salvataggio si apre dopo la chiusura del foglio.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            doc.export(options: o)
        }
    }
}
