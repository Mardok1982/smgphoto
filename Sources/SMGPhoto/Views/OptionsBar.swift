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
        case .brush, .eraser:
            compactSlider("Dimensione", $doc.brushSize, 1...800, format: "%.0f px")
            compactSlider("Durezza", $doc.brushHardness, 0...1, format: "%.0f%%", scale: 100)
            compactSlider("Opacità", $doc.brushOpacity, 0.01...1, format: "%.0f%%", scale: 100)
            Text("[ ] cambia dimensione").font(.caption).foregroundStyle(.secondary)

        case .marquee, .ellipse, .lasso, .subject:
            Picker("", selection: $doc.selectionMode) {
                ForEach(SelectionMode.allCases) { m in
                    Image(systemName: m.icon).help(m.title).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 150)
            compactSlider("Sfumatura bordo", $doc.feather, 0...100, format: "%.0f px")
            if doc.tool == .subject {
                Button("Seleziona soggetto") { doc.selectSubject(at: nil) }
                Text("oppure clic su un oggetto").font(.caption).foregroundStyle(.secondary)
            }
            Button("Inverti") { doc.invertSelection() }
            Button("Deseleziona") { doc.deselect() }.disabled(doc.selection == nil)

        case .move:
            if let l = doc.activeLayer {
                Text("X \(Int(l.offset.x))   Y \(Int(doc.canvasSize.height - l.frame.maxY))")
                    .monospacedDigit().font(.callout)
                Button("Centra nel quadro") {
                    doc.editActive("Centra") {
                        $0.offset = CGPoint(x: ((doc.canvasSize.width - $0.size.width) / 2).rounded(),
                                            y: ((doc.canvasSize.height - $0.size.height) / 2).rounded())
                    }
                }
                Button("Trasforma…") { doc.activeSheet = .transform }
                Text("Frecce: sposta di 1 px (⇧ 10 px)").font(.caption).foregroundStyle(.secondary)
            }

        case .text:
            TextToolOptions(doc: doc)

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
            Button("Riempi selezione") { doc.fillSelection(with: doc.fgColor) }
            Text("Clic sull'immagine: riempie la selezione (⌥ con il colore di sfondo)").foregroundStyle(.secondary)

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
            TextField("Testo", text: Binding(get: { t.text }, set: { v in doc.updateText { $0.text = v } }))
                .frame(width: 200)
            Picker("", selection: Binding(get: { t.fontFamily }, set: { v in doc.updateText { $0.fontFamily = v } })) {
                ForEach(Self.families, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(width: 160)
            TextField("Dimensione", value: Binding(get: { t.fontSize }, set: { v in doc.updateText { $0.fontSize = max(1, v) } }),
                      format: .number)
                .frame(width: 54)
            Toggle("G", isOn: Binding(get: { t.bold }, set: { v in doc.updateText { $0.bold = v } }))
                .toggleStyle(.button).help("Grassetto")
            Toggle("C", isOn: Binding(get: { t.italic }, set: { v in doc.updateText { $0.italic = v } }))
                .toggleStyle(.button).help("Corsivo")
            ColorPicker("", selection: Binding(get: { t.color.color },
                                               set: { v in doc.updateText { $0.color = RGBAColor(color: v) } }))
                .labelsHidden()
        } else {
            Text("Clic sull'immagine per aggiungere un testo; poi modificalo qui.").foregroundStyle(.secondary)
        }
    }
}
