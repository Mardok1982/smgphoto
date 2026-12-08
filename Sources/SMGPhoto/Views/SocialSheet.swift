import SwiftUI
import AppKit

/// Declinazione automatica dell'immagine nei formati social.
struct SocialSheet: View {
    @ObservedObject var doc: EditorDocument
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow

    @State private var selected: Set<String> = SocialFormat.defaultSelection
    @State private var mode: SocialFitMode = .smartCrop
    @State private var bgColor: RGBAColor = .white
    @State private var useJPEG = true
    @State private var quality = 0.9
    @State private var previews: [String: CGImage] = [:]
    @State private var working = false
    @State private var focus: CGRect?
    @State private var focusReady = false
    @State private var message: String?

    private var platforms: [String] {
        var seen: [String] = []
        for f in SocialFormat.all where !seen.contains(f.platform) { seen.append(f.platform) }
        return seen
    }

    var body: some View {
        HStack(spacing: 0) {
            // Elenco formati
            VStack(alignment: .leading, spacing: 8) {
                Text("Formati social").font(.title2.weight(.semibold))
                HStack {
                    Button("Tutti") { selected = Set(SocialFormat.all.map(\.id)) }
                    Button("Nessuno") { selected = [] }
                    Button("Consigliati") { selected = SocialFormat.defaultSelection }
                }
                .controlSize(.small)
                List {
                    ForEach(platforms, id: \.self) { p in
                        Section(p) {
                            ForEach(SocialFormat.all.filter { $0.platform == p }) { f in
                                Toggle(isOn: Binding(get: { selected.contains(f.id) },
                                                     set: { on in if on { selected.insert(f.id) } else { selected.remove(f.id) } })) {
                                    HStack {
                                        Text(f.name)
                                        Spacer()
                                        Text("\(f.width)×\(f.height)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
            .padding(16)
            .frame(width: 330)

            Divider()

            // Opzioni e anteprime
            VStack(alignment: .leading, spacing: 10) {
                Picker("Adattamento", selection: $mode) {
                    ForEach(SocialFitMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(mode.help).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 16) {
                    if mode == .colorBackground {
                        ColorPicker("Colore", selection: Binding(get: { bgColor.color }, set: { bgColor = RGBAColor(color: $0) }),
                                    supportsOpacity: false)
                    }
                    Picker("File", selection: $useJPEG) {
                        Text("JPEG").tag(true)
                        Text("PNG").tag(false)
                    }
                    .frame(width: 150)
                    if useJPEG {
                        Text("Qualità")
                        Slider(value: $quality, in: 0.6...1).frame(width: 110)
                        Text("\(Int(quality * 100))").monospacedDigit()
                    }
                }
                .controlSize(.small)

                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
                        ForEach(SocialFormat.all.filter { selected.contains($0.id) }) { f in
                            tile(f)
                        }
                    }
                    .padding(4)
                }
                .background(Color.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))

                if let message { Text(message).font(.callout).foregroundStyle(.green) }

                HStack {
                    if working { ProgressView().controlSize(.small) }
                    Text("\(selected.count) formati").foregroundStyle(.secondary)
                    Spacer()
                    Button("Chiudi") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Esporta in una cartella…") { exportAll() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(selected.isEmpty || working)
                }
            }
            .padding(16)
        }
        .frame(width: 1000, height: 680)
        .buttonStyle(FoldokiButtonStyle())
        .task { await prepare() }
        .onChange(of: mode) { _, _ in Task { await refreshPreviews() } }
        .onChange(of: bgColor) { _, _ in Task { await refreshPreviews() } }
        .onChange(of: selected) { _, _ in Task { await refreshPreviews() } }
    }

    private func tile(_ f: SocialFormat) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Color.black.opacity(0.3)
                if let img = previews[f.id] {
                    Image(decorative: img, scale: 1).resizable().aspectRatio(contentMode: .fit)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            Text(f.title).font(.caption.weight(.medium)).lineLimit(1)
            Text("\(f.width)×\(f.height) · \(f.ratioLabel)").font(.caption2).foregroundStyle(.secondary)
            Button("Apri e ritocca") { openAsDocument(f) }
                .controlSize(.mini)
        }
    }

    // MARK: Lavoro

    private func prepare() async {
        guard let img = doc.flattenedImage() else { return }
        working = true
        let small = IU.fit(img, maxDimension: 1600)
        let sx = CGFloat(img.width) / CGFloat(small.width)
        let f = await Task.detached(priority: .userInitiated) { SocialResizer.focus(of: small) }.value
        focus = f.map { CGRect(x: $0.minX * sx, y: $0.minY * sx, width: $0.width * sx, height: $0.height * sx) }
        focusReady = true
        working = false
        await refreshPreviews()
    }

    private func refreshPreviews() async {
        guard focusReady, let img = doc.flattenedImage() else { return }
        let formats = SocialFormat.all.filter { selected.contains($0.id) }
        let small = IU.fit(img, maxDimension: 900)
        let k = CGFloat(small.width) / CGFloat(img.width)
        let f = focus.map { CGRect(x: $0.minX * k, y: $0.minY * k, width: $0.width * k, height: $0.height * k) }
        let m = mode, bg = bgColor
        let result: [String: CGImage] = await Task.detached(priority: .userInitiated) {
            var out: [String: CGImage] = [:]
            for fmt in formats {
                // Anteprima ridotta con le stesse proporzioni.
                let s = 300.0 / Double(max(fmt.width, fmt.height))
                let pf = SocialFormat(id: fmt.id, platform: fmt.platform, name: fmt.name,
                                      width: max(1, Int(Double(fmt.width) * s)), height: max(1, Int(Double(fmt.height) * s)))
                if let r = SocialResizer.render(small, format: pf, mode: m, focus: f, background: bg) { out[fmt.id] = r }
            }
            return out
        }.value
        previews = result
    }

    private func exportAll() {
        guard let img = doc.flattenedImage() else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Esporta qui"
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        let formats = SocialFormat.all.filter { selected.contains($0.id) }
        let base = doc.displayName.replacingOccurrences(of: "/", with: "-")
        let m = mode, bg = bgColor, f = focus, jpeg = useJPEG, q = quality
        working = true
        message = nil
        Task {
            let count: Int = await Task.detached(priority: .userInitiated) {
                var n = 0
                for fmt in formats {
                    guard let r = SocialResizer.render(img, format: fmt, mode: m, focus: f, background: bg) else { continue }
                    var o = ExportOptions()
                    o.format = jpeg ? .jpeg : .png
                    o.quality = q
                    o.dpi = 72
                    let url = dir.appendingPathComponent("\(base)_\(fmt.id)_\(fmt.width)x\(fmt.height).\(o.format.fileExtension)")
                    if (try? Exporter.export(r, options: o, to: url)) != nil { n += 1 }
                }
                return n
            }.value
            working = false
            message = "Esportati \(count) file in «\(dir.lastPathComponent)»."
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        }
    }

    private func openAsDocument(_ f: SocialFormat) {
        guard let img = doc.flattenedImage(),
              let r = SocialResizer.render(img, format: f, mode: mode, focus: focus, background: bgColor) else { return }
        let nd = EditorDocument()
        nd.loadImageDocument(r, name: "\(doc.displayName) · \(f.title)")
        openWindow(id: "editor", value: DocumentStore.shared.register(nd))
    }
}
