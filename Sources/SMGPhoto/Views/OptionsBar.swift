import SwiftUI
import AppKit

/// Barra in alto con le opzioni dello strumento attivo.
struct OptionsBar: View {
    @ObservedObject var doc: EditorDocument

    var body: some View {
        HStack(spacing: 14) {
            Label(doc.tool.title, systemImage: doc.tool.icon)
                .font(.callout.weight(.semibold))
                .frame(minWidth: 150, alignment: .leading)
            Divider().frame(height: 22)
            content
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .controlSize(.small)
    }

    @ViewBuilder
    private var content: some View {
        switch doc.tool {
        case .maskBrush:
            Picker("", selection: $doc.maskPaintReveal) {
                Text("Nascondi (nero)").tag(false)
                Text("Mostra (bianco)").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 200)
            compactSlider("Dimensione", $doc.brushSize, 1...800, format: "%.0f px")
            compactSlider("Durezza", $doc.brushHardness, 0...1, format: "%.0f%%", scale: 100)
            compactSlider("Opacità", $doc.brushOpacity, 0.01...1, format: "%.0f%%", scale: 100)
            Text("Dipinge solo sulla maschera del livello · X scambia").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if doc.activeLayer?.mask != nil {
                Button("Elimina maschera") { doc.deleteMask() }
                    .help("Toglie la maschera: l'immagine torna come era")
            }

        case .brush where doc.editingMask && doc.activeLayer?.mask != nil, .eraser where doc.editingMask && doc.activeLayer?.mask != nil:
            Label("Stai dipingendo sulla maschera", systemImage: "theatermasks").foregroundStyle(.orange)
            compactSlider("Dimensione", $doc.brushSize, 1...800, format: "%.0f px")
            compactSlider("Durezza", $doc.brushHardness, 0...1, format: "%.0f%%", scale: 100)
            Text(doc.tool == .eraser ? "La gomma mostra (bianco)" : "Nero nasconde, bianco mostra (colore di primo piano)").font(.caption).foregroundStyle(.secondary)
            Button("Torna all'immagine") { doc.editingMask = false }

        case .brush, .eraser:
            compactSlider("Dimensione", $doc.brushSize, 1...800, format: "%.0f px")
            compactSlider("Durezza", $doc.brushHardness, 0...1, format: "%.0f%%", scale: 100)
            compactSlider("Opacità", $doc.brushOpacity, 0.01...1, format: "%.0f%%", scale: 100)
            Text("[ ] cambia dimensione").font(.caption).foregroundStyle(.secondary)

        case .marquee, .ellipse, .lasso, .polyLasso, .subject:
            Picker("", selection: $doc.selectionMode) {
                ForEach(SelectionMode.allCases) { m in
                    Image(systemName: m.icon).help(m.title).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 150)
            compactSlider("Sfumatura bordo", $doc.feather, 0...100, format: "%.0f px")
            if doc.tool == .polyLasso {
                Text("Clic per i punti · doppio clic, Invio o clic sul primo punto per chiudere · Canc toglie l'ultimo").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if doc.tool == .subject {
                Button("Seleziona soggetto") { doc.selectSubject(at: nil) }
                Text("oppure clic su un oggetto").font(.caption).foregroundStyle(.secondary)
            }
            Button("Inverti") { doc.invertSelection() }
            Button("Deseleziona") { doc.deselect() }.disabled(doc.selection == nil)

        case .move:
            if doc.transformActive {
                Picker("", selection: $doc.transformMode) {
                    ForEach(TransformMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
                Button { doc.viewCommands.send(.commitTransform) } label: { Label("Applica", systemImage: "checkmark") }
                    .keyboardShortcut(.defaultAction)
                Button { doc.viewCommands.send(.cancelTransform) } label: { Label("Annulla", systemImage: "xmark") }
                Text(doc.transformMode == .free
                     ? "Angoli: scala proporzionale (⇧ libera, ⌥ dal centro) · fuori dagli angoli: ruota · ⌘ su un angolo: distorci"
                     : "Trascina gli angoli · Invio applica, Esc annulla")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            } else {
                AlignControls(doc: doc)
                Divider().frame(height: 20)
                Button("Trasforma (⌘T)") { doc.transformActive = true }
                Button("Prospettiva") { doc.transformMode = .perspective; doc.transformActive = true }
                Text("Trascina le maniglie per ingrandire o ruotare").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }

        case .text:
            TextToolOptions(doc: doc)

        case .shape:
            ShapeToolOptions(doc: doc)

        case .crop:
            if doc.cropRect != nil {
                Button("Applica ritaglio") { doc.applyCrop() }.keyboardShortcut(.defaultAction)
                Button("Annulla") { doc.cropRect = nil }
            } else {
                Text("Trascina sull'immagine l'area da tenere").foregroundStyle(.secondary)
            }
            if doc.selection != nil {
                Button("Ritaglia alla selezione") { doc.cropToSelection() }
            }

        case .gradient:
            Text("Trascina per creare una sfumatura dal colore di primo piano a quello di sfondo (dentro la selezione, se c'è).")
                .foregroundStyle(.secondary).lineLimit(1)

        case .fill:
            compactSlider("Tolleranza", $doc.bucketTolerance, 0...255, format: "%.0f")
            Toggle("Contiguo", isOn: $doc.bucketContiguous).toggleStyle(.checkbox)
            Toggle("Tutti i livelli", isOn: $doc.bucketAllLayers).toggleStyle(.checkbox)
            Divider().frame(height: 18)
            Button("Riempi selezione") { doc.fillSelection(with: doc.fgColor) }
            Text("Clic: colore di primo piano · ⌥ clic: colore di sfondo").font(.caption).foregroundStyle(.secondary).lineLimit(1)

        case .eyedropper:
            Text("Clic: colore di primo piano · ⌥ clic: colore di sfondo").foregroundStyle(.secondary)

        case .hand:
            Button("Adatta") { doc.viewCommands.send(.fit) }
            Button("100%") { doc.viewCommands.send(.actual) }
            Text("Tieni premuta la barra spaziatrice per spostarti con qualsiasi strumento").foregroundStyle(.secondary)

        case .zoom:
            Button("Ingrandisci") { doc.viewCommands.send(.zoomIn) }
            Button("Riduci") { doc.viewCommands.send(.zoomOut) }
            Button("Adatta") { doc.viewCommands.send(.fit) }
            Button("100%") { doc.viewCommands.send(.actual) }
        }
    }

    private func compactSlider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                               format: String, scale: Double = 1) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.caption)
            Slider(value: value, in: range).frame(width: 110)
            Text(String(format: format, value.wrappedValue * scale))
                .font(.caption).monospacedDigit().frame(width: 48, alignment: .leading)
        }
    }
}

struct TextToolOptions: View {
    @ObservedObject var doc: EditorDocument
    private static let families: [String] = NSFontManager.shared.availableFontFamilies.sorted()

    var body: some View {
        if let l = doc.activeLayer, l.kind == .text, let t = l.text {
            Picker("", selection: bind(t.fontFamily) { $0.fontFamily = $1 }) {
                ForEach(Self.families, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(width: 150)
            Toggle("G", isOn: bind(t.bold) { $0.bold = $1 }).toggleStyle(.button).help("Grassetto")
            Toggle("C", isOn: bind(t.italic) { $0.italic = $1 }).toggleStyle(.button).help("Corsivo")
            HStack(spacing: 3) {
                TextField("", value: bind(t.fontSize) { $0.fontSize = max(1, $1) }, format: .number.precision(.fractionLength(0...1)))
                    .frame(width: 46)
                Stepper("", value: bind(t.fontSize) { $0.fontSize = max(1, $1) }, in: 1...2000, step: 2).labelsHidden()
                Text("px").font(.caption)
            }
            ColorPicker("", selection: Binding(get: { t.color.color },
                                               set: { v in doc.updateText { $0.color = RGBAColor(color: v) } }),
                        supportsOpacity: false)
                .labelsHidden()
            Picker("", selection: bind(t.align) { $0.align = $1 }) {
                ForEach(TextAlign.allCases) { a in Image(systemName: a.icon).help(a.title).tag(a) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 130)
            HStack(spacing: 3) {
                Image(systemName: "arrow.up.and.down.text.horizontal").help("Interlinea")
                Slider(value: bind(t.lineSpacing) { $0.lineSpacing = $1 }, in: 0.6...3).frame(width: 70)
            }
            HStack(spacing: 3) {
                Image(systemName: "character").help("Spaziatura tra le lettere")
                TextField("", value: bind(t.tracking) { $0.tracking = $1 }, format: .number).frame(width: 44)
            }
            if !t.isBox {
                Text("Trascina sull'immagine per un'area di testo che va a capo").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text("Clic: testo su una riga · Trascina: area di testo che va a capo · Clic su un testo: modificalo")
                .foregroundStyle(.secondary)
        }
    }

    private func bind<T: Equatable>(_ value: T, _ set: @escaping (inout TextProps, T) -> Void) -> Binding<T> {
        Binding(get: { value }, set: { v in doc.updateText { set(&$0, v) } })
    }
}

/// Pulsanti di allineamento e distribuzione (strumento Sposta).
struct AlignControls: View {
    @ObservedObject var doc: EditorDocument

    var body: some View {
        HStack(spacing: 4) {
            Picker("", selection: $doc.alignTarget) {
                ForEach(AlignTarget.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 140)
            .help("Allinea rispetto a…")
            ForEach(Array(AlignEdge.allCases.enumerated()), id: \.offset) { i, e in
                Button { doc.align(e) } label: { Image(systemName: e.icon) }
                    .help(e.title)
                if i == 2 { Divider().frame(height: 16) }
            }
            Divider().frame(height: 16)
            Button { doc.distribute(horizontal: true) } label: { Image(systemName: "distribute.horizontal.center") }
                .help("Distribuisci in orizzontale (almeno 3 livelli)")
            Button { doc.distribute(horizontal: false) } label: { Image(systemName: "distribute.vertical.center") }
                .help("Distribuisci in verticale (almeno 3 livelli)")
        }
        .buttonStyle(.borderless)
    }
}

/// Opzioni delle forme: tipo, riempimento, bordo, angoli. Modifica la forma attiva, oppure la prossima da disegnare.
struct ShapeToolOptions: View {
    @ObservedObject var doc: EditorDocument

    var body: some View {
        let s = doc.activeShape ?? doc.shapeDraft
        let editing = doc.activeShape != nil
        HStack(spacing: 10) {
            Picker("", selection: bind(s.kind) { $0.kind = $1 }) {
                ForEach(ShapeKind.allCases) { k in Image(systemName: k.icon).help(k.title).tag(k) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 170)
            .disabled(editing)

            if s.kind != .line {
                Toggle("Riemp.", isOn: bind(s.fillEnabled) { $0.fillEnabled = $1 }).toggleStyle(.checkbox)
                ColorPicker("", selection: Binding(get: { s.fill.color }, set: { v in doc.updateShape { $0.fill = RGBAColor(color: v) } }))
                    .labelsHidden()
            }
            Divider().frame(height: 18)
            Toggle("Bordo", isOn: bind(s.strokeEnabled || s.kind == .line) { $0.strokeEnabled = $1 }).toggleStyle(.checkbox)
            ColorPicker("", selection: Binding(get: { s.stroke.color }, set: { v in doc.updateShape { $0.stroke = RGBAColor(color: v) } }))
                .labelsHidden()
            HStack(spacing: 3) {
                Slider(value: bind(s.strokeWidth) { $0.strokeWidth = $1 }, in: 0.5...200).frame(width: 80)
                TextField("", value: bind(s.strokeWidth) { $0.strokeWidth = max(0.5, $1) }, format: .number.precision(.fractionLength(0...1)))
                    .frame(width: 40)
                Text("px").font(.caption)
            }
            if s.kind != .line {
                Picker("", selection: bind(s.strokeAlign) { $0.strokeAlign = $1 }) {
                    ForEach(StrokeAlign.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 92)
            }
            Toggle("Tratteggio", isOn: bind(s.dashed) { $0.dashed = $1 }).toggleStyle(.checkbox)

            if s.kind.hasCorners {
                Divider().frame(height: 18)
                Image(systemName: "square.dashed").help("Raggio degli angoli")
                TextField("", value: bind(s.radii.first ?? 0) { p, v in p.radii = [v, v, v, v].map { max(0, $0) } }, format: .number.precision(.fractionLength(0)))
                    .frame(width: 40)
                    .help("Raggio degli angoli (puoi anche trascinare i pallini sulla forma; ⌥ per un solo angolo)")
                Picker("", selection: bind(s.cornerStyle) { $0.cornerStyle = $1 }) {
                    ForEach(CornerStyle.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 150)
            }
            if s.kind == .polygon || s.kind == .star {
                Stepper("Lati \(s.sides)", value: bind(s.sides) { $0.sides = max(3, min(64, $1)) }, in: 3...64)
                    .font(.caption)
            }
            if s.kind == .star {
                Slider(value: bind(s.starInset) { $0.starInset = $1 }, in: 0.1...0.9).frame(width: 60)
                    .help("Profondità delle punte")
            }
        }
        .controlSize(.small)
    }

    private func bind<T: Equatable>(_ value: T, _ set: @escaping (inout ShapeProps, T) -> Void) -> Binding<T> {
        Binding(get: { value }, set: { v in doc.updateShape { set(&$0, v) } })
    }
}
