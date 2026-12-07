import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct LayersPanel: View {
    @ObservedObject var doc: EditorDocument
    @State private var renaming: UUID?
    @State private var nameDraft = ""

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Livelli").font(.headline)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)

            if let l = doc.activeLayer {
                HStack(spacing: 6) {
                    Picker("", selection: Binding(get: { l.blendMode },
                                                  set: { v in doc.editActive("Metodo di fusione") { $0.blendMode = v } })) {
                        ForEach(LayerBlendMode.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                    Text("Opacità").font(.caption)
                    Slider(value: Binding(get: { l.opacity },
                                          set: { v in doc.editActive("Opacità", coalesce: "opacity") { $0.opacity = v } }),
                           in: 0...1)
                    Text("\(Int((l.opacity * 100).rounded()))%")
                        .font(.caption).monospacedDigit().frame(width: 34, alignment: .trailing)
                }
                .controlSize(.small)
                .padding(.horizontal, 10)
            }

            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(doc.layers.reversed().enumerated()), id: \.element.id) { index, layer in
                        row(layer)
                            .onDrag { NSItemProvider(object: layer.id.uuidString as NSString) }
                            .onDrop(of: [.text], isTargeted: nil) { providers in
                                dropLayer(providers, at: index)
                            }
                    }
                }
            }
            .background(Color.black.opacity(0.15))

            HStack(spacing: 14) {
                iconButton("plus.square", "Nuovo livello") { doc.newEmptyLayer() }
                iconButton("plus.square.on.square", "Duplica livello") { doc.duplicateLayer() }
                iconButton("circle.rectangle.filled.pattern.diagonalline", "Aggiungi maschera (dalla selezione)") { doc.addMaskFromSelection() }
                iconButton("arrow.up", "Porta su") { doc.moveActiveLayer(up: true) }
                iconButton("arrow.down", "Porta giù") { doc.moveActiveLayer(up: false) }
                iconButton("square.stack.3d.down.right", "Unisci sotto") { doc.mergeDown() }
                Spacer()
                iconButton("trash", "Elimina livello") { doc.deleteLayer() }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    private func iconButton(_ icon: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon) }
            .buttonStyle(.plain)
            .help(help)
    }

    private func dropLayer(_ providers: [NSItemProvider], at displayIndex: Int) -> Bool {
        guard let p = providers.first else { return false }
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String, let id = UUID(uuidString: s) else { return }
            Task { @MainActor in doc.moveLayer(id: id, toDisplayIndex: displayIndex) }
        }
        return true
    }

    @ViewBuilder
    private func row(_ layer: Layer) -> some View {
        let active = layer.id == doc.activeLayerID
        let alsoSelected = doc.selectedLayerIDs.contains(layer.id)
        HStack(spacing: 8) {
            Button { doc.toggleVisibility(layer.id) } label: {
                Image(systemName: layer.visible ? "eye" : "eye.slash")
                    .frame(width: 18)
                    .foregroundStyle(layer.visible ? .primary : .secondary)
            }
            .buttonStyle(.plain)

            thumb(doc.thumbnail(for: layer))
            if let m = doc.maskThumbnail(for: layer) {
                thumb(m)
                    .opacity(layer.maskEnabled ? 1 : 0.35)
                    .onTapGesture { doc.activeLayerID = layer.id; doc.toggleMaskEnabled() }
                    .help("Maschera di livello (clic per attivare/disattivare)")
            }

            if renaming == layer.id {
                TextField("", text: $nameDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { doc.rename(layer.id, to: nameDraft); renaming = nil }
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(layer.name).lineLimit(1)
                    if layer.blendMode != .normal || !layer.adjust.isIdentity || layer.effects.any {
                        Text(badges(layer)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            if layer.kind == .text { Image(systemName: "textformat").foregroundStyle(.secondary) }
            if layer.kind == .shape { Image(systemName: layer.shape?.kind.icon ?? "square.on.circle").foregroundStyle(.secondary) }
            Button { doc.toggleLock(layer.id) } label: {
                Image(systemName: layer.locked ? "lock.fill" : "lock.open")
                    .foregroundStyle(layer.locked ? .primary : .tertiary)
            }
            .buttonStyle(.plain)
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(active ? Color.accentColor.opacity(0.35) : alsoSelected ? Color.accentColor.opacity(0.18) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { nameDraft = layer.name; renaming = layer.id }
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) {
                doc.toggleLayerSelection(layer.id)
            } else {
                doc.selectOnly(layer.id)
            }
            if renaming != layer.id { renaming = nil }
        }
        .contextMenu {
            Button("Rinomina") { nameDraft = layer.name; renaming = layer.id }
            Button("Duplica") { doc.activeLayerID = layer.id; doc.duplicateLayer() }
            Button("Unisci sotto") { doc.activeLayerID = layer.id; doc.mergeDown() }
            Divider()
            Button("Aggiungi maschera dalla selezione") { doc.activeLayerID = layer.id; doc.addMaskFromSelection() }
            if layer.mask != nil {
                Button("Inverti maschera") { doc.activeLayerID = layer.id; doc.invertMask() }
                Button("Applica maschera") { doc.activeLayerID = layer.id; doc.applyMask() }
                Button("Elimina maschera") { doc.activeLayerID = layer.id; doc.deleteMask() }
            }
            if layer.kind != .raster {
                Button("Rasterizza") { doc.activeLayerID = layer.id; doc.rasterizeText() }
            }
            Divider()
            Button("Elimina", role: .destructive) { doc.activeLayerID = layer.id; doc.deleteLayer() }
        }
    }

    private func badges(_ l: Layer) -> String {
        var parts: [String] = []
        if l.blendMode != .normal { parts.append(l.blendMode.title) }
        if !l.adjust.isIdentity { parts.append("regolazioni") }
        if l.effects.any { parts.append("effetti") }
        return parts.joined(separator: " · ")
    }

    private func thumb(_ img: CGImage) -> some View {
        Image(decorative: img, scale: 1)
            .resizable()
            .interpolation(.medium)
            .aspectRatio(contentMode: .fit)
            .frame(width: 36, height: 36)
            .background(Color(white: 0.75))
            .border(Color.black.opacity(0.4), width: 0.5)
    }
}
