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
                        LayerRowView(data: rowData(layer), doc: doc, nameDraft: $nameDraft, renaming: $renaming)
                            .equatable()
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
        Button(action: action) { Image(systemName: icon).frame(width: 22, height: 20) }
            .buttonStyle(.plain)
            .hoverHand()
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

    private func rowData(_ layer: Layer) -> LayerRowData {
        LayerRowData(id: layer.id, name: layer.name, visible: layer.visible, locked: layer.locked, kind: layer.kind,
                     shapeIcon: layer.shape?.kind.icon, thumb: doc.thumbnail(for: layer),
                     maskThumb: doc.maskThumbnail(for: layer), maskEnabled: layer.maskEnabled,
                     maskTargeted: doc.editingMask && layer.id == doc.activeLayerID,
                     maskViewed: doc.viewMaskID == layer.id,
                     hasMask: layer.mask != nil, active: layer.id == doc.activeLayerID,
                     selected: doc.selectedLayerIDs.contains(layer.id), badges: badges(layer),
                     renaming: renaming == layer.id)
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

/// Dati di una riga del pannello Livelli: la riga si ridisegna solo se questi cambiano.
struct LayerRowData: Equatable {
    var id: UUID
    var name: String
    var visible: Bool
    var locked: Bool
    var kind: LayerKind
    var shapeIcon: String?
    var thumb: CGImage
    var maskThumb: CGImage?
    var maskEnabled: Bool
    var maskTargeted: Bool
    var maskViewed: Bool
    var hasMask: Bool
    var active: Bool
    var selected: Bool
    var badges: String
    var renaming: Bool

    static func == (a: LayerRowData, b: LayerRowData) -> Bool {
        a.id == b.id && a.name == b.name && a.visible == b.visible && a.locked == b.locked && a.kind == b.kind &&
        a.shapeIcon == b.shapeIcon && a.thumb === b.thumb && a.maskThumb === b.maskThumb &&
        a.maskEnabled == b.maskEnabled && a.maskTargeted == b.maskTargeted && a.maskViewed == b.maskViewed && a.hasMask == b.hasMask && a.active == b.active &&
        a.selected == b.selected && a.badges == b.badges && a.renaming == b.renaming
    }
}

struct LayerRowView: View, Equatable {
    let data: LayerRowData
    let doc: EditorDocument
    @Binding var nameDraft: String
    @Binding var renaming: UUID?

    static func == (a: LayerRowView, b: LayerRowView) -> Bool { a.data == b.data }

    var body: some View {
        let id = data.id
        HStack(spacing: 8) {
            Button { doc.toggleVisibility(id) } label: {
                Image(systemName: data.visible ? "eye" : "eye.slash")
                    .frame(width: 18)
                    .foregroundStyle(data.visible ? .primary : .secondary)
            }
            .buttonStyle(.plain)

            thumb(data.thumb)
                .overlay(RoundedRectangle(cornerRadius: 2)
                    .stroke(data.active && !data.maskTargeted ? Color.white : Color.clear, lineWidth: 1.5))
                .onTapGesture { doc.selectOnly(id) }
            if let m = data.maskThumb {
                thumb(m)
                    .overlay(alignment: .center) {
                        if !data.maskEnabled {
                            Image(systemName: "xmark").font(.system(size: 22, weight: .bold)).foregroundStyle(.red)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 2)
                        .stroke(data.maskTargeted ? Color.white : (data.maskViewed ? Color.orange : Color.clear), lineWidth: 1.5))
                    .onTapGesture {
                        let f = NSEvent.modifierFlags
                        if f.contains(.shift) { doc.activeLayerID = id; doc.toggleMaskEnabled() }
                        else if f.contains(.command) { doc.loadMaskAsSelection(id) }
                        else if f.contains(.option) { doc.toggleMaskView(id) }
                        else { doc.targetMask(id) }
                    }
                    .help("Clic: seleziona la maschera · ⇧ clic: disattiva/attiva · ⌥ clic: mostra la maschera · ⌘ clic: carica come selezione · clic destro: altre opzioni")
                    .contextMenu {
                        Button("Seleziona la maschera (per dipingerla)") { doc.targetMask(id) }
                        Button(data.maskEnabled ? "Disattiva maschera" : "Attiva maschera") { doc.activeLayerID = id; doc.toggleMaskEnabled() }
                        Button(data.maskViewed ? "Torna all'immagine" : "Mostra solo la maschera") { doc.toggleMaskView(id) }
                        Button("Carica come selezione") { doc.loadMaskAsSelection(id) }
                        Divider()
                        Button("Inverti maschera") { doc.activeLayerID = id; doc.invertMask() }
                        Button("Applica maschera (rende definitivo)") { doc.activeLayerID = id; doc.applyMask() }
                        Divider()
                        Button("Elimina maschera (torna all'originale)", role: .destructive) { doc.activeLayerID = id; doc.deleteMask() }
                    }
            }

            if data.renaming {
                TextField("", text: $nameDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { doc.rename(id, to: nameDraft); renaming = nil }
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(data.name).lineLimit(1)
                    if !data.badges.isEmpty {
                        Text(data.badges).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            if data.kind == .text { Image(systemName: "textformat").foregroundStyle(.secondary) }
            if data.kind == .shape { Image(systemName: data.shapeIcon ?? "square.on.circle").foregroundStyle(.secondary) }
            Button { doc.toggleLock(id) } label: {
                Image(systemName: data.locked ? "lock.fill" : "lock.open")
                    .foregroundStyle(data.locked ? .primary : .tertiary)
            }
            .buttonStyle(.plain)
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(data.active ? Color.accentColor.opacity(0.35) : data.selected ? Color.accentColor.opacity(0.18) : Color.clear)
        .contentShape(Rectangle())
        .hoverHand(corner: 0)
        .onTapGesture(count: 2) { nameDraft = data.name; renaming = id }
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) {
                doc.toggleLayerSelection(id)
            } else {
                doc.selectOnly(id)
            }
            if renaming != id { renaming = nil }
        }
        .contextMenu {
            Button("Rinomina") { nameDraft = data.name; renaming = id }
            Button("Duplica") { doc.activeLayerID = id; doc.duplicateLayer() }
            Button("Unisci sotto") { doc.activeLayerID = id; doc.mergeDown() }
            Divider()
            Button("Aggiungi maschera dalla selezione") { doc.activeLayerID = id; doc.addMaskFromSelection() }
            if data.hasMask {
                Button("Inverti maschera") { doc.activeLayerID = id; doc.invertMask() }
                Button("Applica maschera") { doc.activeLayerID = id; doc.applyMask() }
                Button("Elimina maschera") { doc.activeLayerID = id; doc.deleteMask() }
            }
            if data.kind != .raster {
                Button("Rasterizza") { doc.activeLayerID = id; doc.rasterizeText() }
            }
            Divider()
            Button("Elimina", role: .destructive) { doc.activeLayerID = id; doc.deleteLayer() }
        }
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
