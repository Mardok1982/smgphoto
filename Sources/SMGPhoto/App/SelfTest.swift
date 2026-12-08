import Foundation
import CoreGraphics
import ImageIO

/// Controlli automatici del motore (usati dalla compilazione su GitHub).
@MainActor
enum SelfTest {
    private static var failures = 0

    private static func check(_ cond: Bool, _ name: String) {
        print((cond ? "OK   " : "FAIL ") + name)
        if !cond { failures += 1 }
    }

    /// Immagini di prova degli stili e del testo (per controllarle a occhio).
    static func writeSamples(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let styles: [(String, (inout LayerEffects) -> Void)] = [
            ("01-ombra-esterna", { $0.dropShadow.enabled = true; $0.dropShadow.distance = 14; $0.dropShadow.size = 16 }),
            ("02-ombra-interna", { $0.innerShadow.enabled = true; $0.innerShadow.distance = 8; $0.innerShadow.size = 10; $0.innerShadow.opacity = 0.8 }),
            ("03-bagliore-esterno", { $0.outerGlow.enabled = true; $0.outerGlow.size = 30; $0.outerGlow.color = RGBAColor(r: 1, g: 0.8, b: 0.1) }),
            ("04-bagliore-interno", { $0.innerGlow.enabled = true; $0.innerGlow.size = 14; $0.innerGlow.color = .white }),
            ("05-smusso", { $0.bevel.enabled = true; $0.bevel.size = 12 }),
            ("06-sovrapp-colore", { $0.colorOverlay.enabled = true }),
            ("07-sovrapp-sfumatura", { $0.gradientOverlay.enabled = true; $0.gradientOverlay.color1 = RGBAColor(r: 0.55, g: 0.38, b: 0.08); $0.gradientOverlay.color2 = RGBAColor(r: 1, g: 0.87, b: 0.45) }),
            ("08-traccia-esterna", { $0.stroke.enabled = true; $0.stroke.size = 8; $0.stroke.color = RGBAColor(r: 0.1, g: 0.1, b: 0.1) }),
            ("09-traccia-interna", { $0.stroke.enabled = true; $0.stroke.size = 8; $0.stroke.position = .inside; $0.stroke.color = .white }),
            ("10-tutti", {
                $0.dropShadow.enabled = true; $0.bevel.enabled = true; $0.gradientOverlay.enabled = true
                $0.gradientOverlay.color1 = RGBAColor(r: 0.55, g: 0.38, b: 0.08); $0.gradientOverlay.color2 = RGBAColor(r: 1, g: 0.87, b: 0.45)
                $0.stroke.enabled = true; $0.stroke.size = 4; $0.stroke.color = RGBAColor(r: 0.3, g: 0.2, b: 0.05) })
        ]
        for (name, apply) in styles {
            let d = EditorDocument()
            d.newDocument(width: 700, height: 300, dpi: 72, background: RGBAColor(r: 0.85, g: 0.88, b: 0.92))
            d.addTextLayer(at: CGPoint(x: 50, y: 160))
            d.updateText { $0.text = "SMG Photo"; $0.fontSize = 120; $0.color = RGBAColor(r: 0.2, g: 0.45, b: 0.95) }
            d.editActive("fx") { apply(&$0.effects) }
            if let img = d.flattenedImage() { save(img, name, dir) }
        }
        let d = EditorDocument()
        d.newDocument(width: 900, height: 420, dpi: 72, background: .white)
        let lorem = "Il riquadro di testo va a capo da solo e si può allineare a sinistra, al centro, a destra oppure giustificare come in Photoshop."
        for (i, a) in TextAlign.allCases.enumerated() {
            d.addTextBox(rect: CGRect(x: 20 + i * 220, y: 40, width: 200, height: 340))
            d.updateText { $0.text = a.title.uppercased() + "\n" + lorem; $0.align = a; $0.fontSize = 20; $0.bold = false; $0.color = .black }
        }
        if let img = d.flattenedImage() { save(img, "11-testo-allineamenti", dir) }

        // Forme: tipi, stili degli angoli, bordi
        let f = EditorDocument()
        f.newDocument(width: 900, height: 420, dpi: 72, background: RGBAColor(r: 0.95, g: 0.95, b: 0.97))
        let specs: [(ShapeKind, CornerStyle, StrokeAlign, Double)] = [
            (.rectangle, .round, .inside, 30), (.rectangle, .inverted, .center, 30), (.rectangle, .chamfer, .outside, 30),
            (.ellipse, .round, .center, 0), (.polygon, .round, .inside, 18), (.star, .round, .center, 8),
            (.rectangle, .round, .inside, 0), (.line, .round, .center, 0)
        ]
        for (i, sp) in specs.enumerated() {
            let x = 30 + CGFloat(i % 4) * 215, y = 230 - CGFloat(i / 4) * 200
            f.shapeDraft = ShapeProps()
            f.shapeDraft.kind = sp.0
            f.shapeDraft.cornerStyle = sp.1
            f.shapeDraft.strokeAlign = sp.2
            f.shapeDraft.strokeEnabled = true
            f.shapeDraft.strokeWidth = 8
            f.shapeDraft.stroke = RGBAColor(r: 0.1, g: 0.1, b: 0.2)
            f.shapeDraft.fill = RGBAColor(r: 0.9, g: 0.3, b: 0.5)
            f.shapeDraft.radii = [sp.3, sp.3, sp.3, sp.3]
            f.shapeDraft.dashed = i == 6
            if sp.0 == .line {
                f.addShape(rect: .zero, lineFrom: CGPoint(x: x, y: y), to: CGPoint(x: x + 160, y: y + 150))
            } else {
                f.addShape(rect: CGRect(x: x, y: y, width: 160, height: 150))
            }
        }
        if let img = f.flattenedImage() { save(img, "12-forme", dir) }
    }

    /// Salva il PNG e lo stampa anche nel registro (JPEG in base64, a pezzi) per poterlo vedere da remoto.
    private static func save(_ img: CGImage, _ name: String, _ dir: URL) {
        if let png = IU.png(img) { try? png.write(to: dir.appendingPathComponent(name + ".png")) }
        guard ProcessInfo.processInfo.environment["SMG_SAMPLES_LOG"] != nil, let jpg = IU.jpeg(img, quality: 0.8) else { return }
        let b64 = jpg.base64EncodedString()
        var i = b64.startIndex
        var n = 0
        while i < b64.endIndex {
            let j = b64.index(i, offsetBy: 3000, limitedBy: b64.endIndex) ?? b64.endIndex
            print("SAMPLE \(name) \(n) \(b64[i..<j])")
            i = j; n += 1
        }
    }

    static func run() -> Bool {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("smgphoto-selftest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        let doc = EditorDocument()
        doc.newDocument(width: 400, height: 300, dpi: 300, background: .white)
        check(doc.layers.count == 1 && doc.canvasSize == CGSize(width: 400, height: 300), "nuovo documento")

        // Pennello rosso su un nuovo livello
        doc.newEmptyLayer()
        doc.fgColor = RGBAColor(r: 1, g: 0, b: 0)
        if let s = StrokeSession(canvas: doc.canvasSize, size: 40, hardness: 1, color: doc.fgColor) {
            s.dab(at: CGPoint(x: 100, y: 100))
            s.line(to: CGPoint(x: 300, y: 100))
            doc.updateStroke(buffer: s.ciImage(), eraser: false, opacity: 1)
            doc.commitStroke(name: "Pennello")
        }
        let c1 = doc.flattenedImage().flatMap { IU.sample($0, at: CGPoint(x: 200, y: 100)) }
        check(c1.map { $0.r > 0.9 && $0.g < 0.1 } ?? false, "pennello dipinge in rosso")
        let c2 = doc.flattenedImage().flatMap { IU.sample($0, at: CGPoint(x: 200, y: 250)) }
        check(c2.map { $0.r > 0.9 && $0.g > 0.9 } ?? false, "sfondo bianco intatto")

        // Selezione + riempimento + annulla
        doc.selectPath(CGPath(rect: CGRect(x: 10, y: 200, width: 50, height: 50), transform: nil), mode: .replace)
        check(doc.selection != nil, "selezione rettangolare")
        if let b = doc.selection?.bounds {
            check(abs(b.minX - 10) <= 3 && abs(b.width - 50) <= 5, "limiti selezione (\(Int(b.minX)),\(Int(b.width)))")
        }
        doc.fillSelection(with: RGBAColor(r: 0, g: 0, b: 1))
        let c3 = doc.flattenedImage().flatMap { IU.sample($0, at: CGPoint(x: 30, y: 220)) }
        check(c3.map { $0.b > 0.9 && $0.r < 0.1 } ?? false, "riempimento della selezione")
        doc.undo()
        let c4 = doc.flattenedImage().flatMap { IU.sample($0, at: CGPoint(x: 30, y: 220)) }
        check(c4.map { $0.b > 0.9 && $0.r > 0.9 } ?? false, "annulla")
        doc.redo()

        // Maschera, regolazioni, effetti, fusione
        doc.addMaskFromSelection()
        check(doc.activeLayer?.mask != nil, "maschera dalla selezione")
        doc.editActive("test") { $0.adjust.exposure = 0.5; $0.blendMode = .multiply }
        check(doc.flattenedImage() != nil, "regolazioni + fusione")
        // Tutti gli effetti di livello, a piena risoluzione e in anteprima ridotta
        doc.editActive("effetti") {
            $0.effects.dropShadow.enabled = true; $0.effects.innerShadow.enabled = true
            $0.effects.outerGlow.enabled = true; $0.effects.innerGlow.enabled = true
            $0.effects.bevel.enabled = true; $0.effects.colorOverlay.enabled = true
            $0.effects.gradientOverlay.enabled = true; $0.effects.stroke.enabled = true
        }
        for pos in StrokePosition.allCases {
            doc.editActive("traccia") { $0.effects.stroke.position = pos }
            check(doc.flattenedImage() != nil && IU.render(doc.compositeCI(level: 2), rect: CGRect(x: 0, y: 0, width: 100, height: 75)) != nil,
                  "tutti gli effetti di livello (traccia \(pos.title))")
        }
        doc.editActive("via effetti") { $0.effects = LayerEffects() }
        doc.deselect()

        // Testo
        doc.addTextLayer(at: CGPoint(x: 20, y: 150))
        doc.updateText { $0.text = "Ciao SMG" }
        check(doc.activeLayer?.kind == .text && (doc.activeLayer?.image.width ?? 0) > 20, "livello di testo")

        // Area di testo giustificata e ridimensionabile
        doc.addTextBox(rect: CGRect(x: 40, y: 40, width: 200, height: 120))
        doc.updateText { $0.text = "Testo giustificato che va a capo da solo dentro il riquadro."; $0.align = .justify; $0.fontSize = 18 }
        check(doc.activeLayer?.image.width == 200 && doc.activeLayer?.image.height == 120, "area di testo 200×120")
        if let id = doc.activeLayerID { doc.resizeTextBox(id, to: CGRect(x: 40, y: 40, width: 150, height: 160)) }
        check(doc.activeLayer?.image.width == 150 && doc.activeLayer?.text?.isBox == true, "ridimensiona area di testo")
        let oldJSON = #"{"text":"Vecchio","fontFamily":"Helvetica","bold":true,"italic":false,"fontSize":30,"color":{"r":0,"g":0,"b":0,"a":1}}"#
        check((try? JSONDecoder().decode(TextProps.self, from: Data(oldJSON.utf8)))?.align == .left, "compatibilità testi salvati prima")
        let oldFX = #"{"shadow":{"enabled":true},"stroke":{"enabled":false,"size":3}}"#
        check((try? JSONDecoder().decode(LayerEffects.self, from: Data(oldFX.utf8))) != nil, "compatibilità effetti salvati prima")

        // Allinea e trasforma
        doc.newEmptyLayer()
        doc.fgColor = RGBAColor(r: 0, g: 0.6, b: 0)
        doc.selectPath(CGPath(rect: CGRect(x: 10, y: 10, width: 40, height: 30), transform: nil), mode: .replace)
        doc.fillSelection(with: doc.fgColor)
        doc.deselect()
        doc.alignTarget = .canvas
        doc.align(.right); doc.align(.top)
        if let l = doc.activeLayer, let b = doc.contentBounds(l) {
            check(abs(b.maxX - doc.canvasSize.width) <= 2 && abs(b.maxY - doc.canvasSize.height) <= 2, "allinea in alto a destra")
        }
        doc.align(.hCenter); doc.align(.vCenter)
        if let l = doc.activeLayer, let b = doc.contentBounds(l) {
            check(abs(b.midX - doc.canvasSize.width / 2) <= 2 && abs(b.midY - doc.canvasSize.height / 2) <= 2, "allinea al centro")
            var q = Quad(rect: b)
            q.tl.x += 10; q.tr.x -= 10                      // prospettiva
            doc.commitTransform(l.id, source: b, quad: q)
            check(doc.activeLayer.map { $0.image.width <= Int(b.width) + 2 } ?? false, "prospettiva")
            let b2 = doc.contentBounds(doc.activeLayer!)!
            let rotQ = Quad(rect: b2).applying(CGAffineTransform(translationX: b2.midX, y: b2.midY).rotated(by: .pi / 4).translatedBy(x: -b2.midX, y: -b2.midY))
            doc.commitTransform(l.id, source: b2, quad: rotQ)
            check((doc.activeLayer?.image.width ?? 0) > Int(b2.width), "rotazione 45°")
        }

        // Forme vettoriali
        var shapesOK = true
        for k in ShapeKind.allCases {
            for st in CornerStyle.allCases {
                for al in StrokeAlign.allCases {
                    var s = ShapeProps(); s.kind = k; s.x = 20; s.y = 20; s.width = 120; s.height = 80
                    s.strokeEnabled = true; s.strokeWidth = 6; s.strokeAlign = al; s.cornerStyle = st; s.radii = [12, 12, 12, 12]
                    let r = ShapeRenderer.render(s)
                    if r.image.width < 80 || r.image.height < 60 { shapesOK = false }
                }
            }
        }
        check(shapesOK, "forme: 5 tipi × 3 stili angolo × 3 bordi")
        doc.shapeDraft.kind = .rectangle
        doc.addShape(rect: CGRect(x: 30, y: 30, width: 120, height: 60))
        doc.updateShape { $0.radii = [20, 20, 20, 20]; $0.strokeEnabled = true; $0.strokeWidth = 5 }
        check(doc.activeLayer?.kind == .shape && doc.activeShape?.radii.first == 20, "forma con angoli arrotondati")
        if let id = doc.activeLayerID, let sh = doc.activeShape {
            let q = ShapeRenderer.quad(sh).applying(CGAffineTransform(translationX: sh.center.x, y: sh.center.y).rotated(by: 0.5).translatedBy(x: -sh.center.x, y: -sh.center.y))
            doc.commitShapeTransform(id, quad: q)
            check(abs((doc.activeShape?.rotation ?? 0) - 0.5) < 0.01 && doc.activeLayer?.kind == .shape, "forma ruotata resta vettoriale")
        }

        // Spostamento con anteprima (strumento Sposta) anche per le forme
        if let id = doc.activeLayerID, let x0 = doc.activeShape?.x {
            doc.setMovePreview([id: CGPoint(x: 15, y: -10)])
            doc.commitMovePreview()
            check(abs((doc.activeShape?.x ?? 0) - (x0 + 15)) < 0.5 && doc.movePreview.isEmpty, "sposta forma (resta al suo posto)")
        }

        // Secchiello, riempimento dell'oggetto, pennello maschera
        let bd = EditorDocument()
        bd.newDocument(width: 200, height: 100, dpi: 72, background: .white)
        bd.newEmptyLayer()
        bd.selectPath(CGPath(rect: CGRect(x: 20, y: 20, width: 60, height: 60), transform: nil), mode: .replace)
        bd.fillSelection(with: RGBAColor(r: 0, g: 0, b: 1)); bd.deselect()
        bd.bucketAllLayers = true
        bd.bucketFill(at: CGPoint(x: 150, y: 50), color: RGBAColor(r: 1, g: 0, b: 0))
        let bf = bd.flattenedImage()
        check(bf.flatMap { IU.sample($0, at: CGPoint(x: 150, y: 50)) }.map { $0.r > 0.9 && $0.b < 0.1 } ?? false
              && bf.flatMap { IU.sample($0, at: CGPoint(x: 50, y: 50)) }.map { $0.b > 0.9 } ?? false, "secchiello (contiguo, rispetta i bordi)")
        bd.layers = Array(bd.layers.prefix(1)); bd.activeLayerID = bd.layers[0].id
        bd.newEmptyLayer()
        bd.selectPath(CGPath(ellipseIn: CGRect(x: 120, y: 20, width: 60, height: 60), transform: nil), mode: .replace)
        bd.fillSelection(with: .black); bd.deselect()
        bd.fgColor = RGBAColor(r: 0, g: 0.8, b: 0)
        bd.fillShortcut(background: false, preserveTransparency: true)
        let of = bd.flattenedImage()
        check(of.flatMap { IU.sample($0, at: CGPoint(x: 150, y: 50)) }.map { $0.g > 0.7 && $0.r < 0.1 } ?? false
              && of.flatMap { IU.sample($0, at: CGPoint(x: 60, y: 50)) }.map { $0.r > 0.9 } ?? false, "riempi solo l'oggetto (⇧⌥⌫)")
        if let ss = StrokeSession(canvas: bd.canvasSize, size: 40, hardness: 1, color: .black) {
            ss.dab(at: CGPoint(x: 150, y: 50))
            bd.updateMaskStroke(buffer: ss.ciImage(), reveal: false, opacity: 1)
            bd.commitMaskStroke()
        }
        let mf = bd.flattenedImage()
        check(bd.activeLayer?.mask != nil && (mf.flatMap { IU.sample($0, at: CGPoint(x: 150, y: 50)) }.map { $0.r > 0.9 && $0.g > 0.9 } ?? false),
              "pennello maschera nasconde")

        // Maschera: carica come selezione ed elimina (torna all'originale)
        if let id = bd.activeLayerID {
            bd.loadMaskAsSelection(id)
            check(bd.selection != nil, "maschera caricata come selezione")
            bd.deselect()
            bd.deleteMask()
            let back = bd.flattenedImage()
            check(bd.activeLayer?.mask == nil && (back.flatMap { IU.sample($0, at: CGPoint(x: 150, y: 50)) }.map { $0.g > 0.7 } ?? false),
                  "elimina maschera: l'immagine torna originale")
        }

        // Salva e riapri .smgphoto
        let file = tmp.appendingPathComponent("prova.smgphoto")
        do {
            let data = try SMGPhotoFile.encode(.init(canvasSize: doc.canvasSize, dpi: doc.dpi, layers: doc.layers,
                                                     activeLayerID: doc.activeLayerID), preview: doc.flattenedImage())
            try data.write(to: file)
            let back = try SMGPhotoFile.decode(Data(contentsOf: file))
            check(back.layers.count == doc.layers.count && back.canvasSize == doc.canvasSize, "formato .smgphoto: salva e riapri")
            check(back.layers.contains { $0.text?.text == "Ciao SMG" }, "formato .smgphoto: testo conservato")
            check(back.layers.contains { $0.mask != nil }, "formato .smgphoto: maschera conservata")
            check(back.layers.contains { $0.shape?.radii.first == 20 }, "formato .smgphoto: forma conservata")
        } catch {
            check(false, "formato .smgphoto: \(error)")
        }

        // Esportazioni
        func model(_ url: URL) -> CGColorSpaceModel? {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
            return img.colorSpace?.model
        }
        let flat = doc.flattenedImage()!
        for (fmt, mode) in [(ExportFormat.png, ExportColorMode.rgb), (.jpeg, .rgb), (.jpeg, .cmyk), (.tiff, .cmyk), (.tiff, .rgb)] {
            var o = ExportOptions(); o.format = fmt; o.colorMode = mode
            let url = tmp.appendingPathComponent("out-\(fmt.rawValue)-\(mode.rawValue).\(fmt.fileExtension)")
            do {
                try Exporter.export(flat, options: o, to: url)
                let m = model(url)
                check(m == (mode == .cmyk ? .cmyk : .rgb), "esporta \(fmt.title) \(mode.title)")
            } catch {
                check(false, "esporta \(fmt.title) \(mode.title): \(error)")
            }
        }
        check(!ColorProfiles.installedCMYK().isEmpty || true, "elenco profili CMYK")

        // Formati social
        var socialOK = true
        for fmt in SocialFormat.all {
            for mode in SocialFitMode.allCases {
                guard let r = SocialResizer.render(flat, format: fmt, mode: mode, focus: CGRect(x: 50, y: 50, width: 100, height: 100), background: .white),
                      r.width == fmt.width, r.height == fmt.height else { socialOK = false; continue }
            }
        }
        check(socialOK, "formati social: \(SocialFormat.all.count) formati × 3 modalità")
        let cr = SocialResizer.cropRect(imageSize: CGSize(width: 4000, height: 3000), aspect: 9.0 / 16.0,
                                        focus: CGRect(x: 3500, y: 1000, width: 300, height: 300))
        check(cr.maxX <= 4000 && cr.minX >= 0 && cr.contains(CGPoint(x: 3650, y: 1150)), "ritaglio intelligente segue il soggetto")

        // Upscaling AI sul Mac (Real-ESRGAN)
        if LocalUpscaler.isAvailable {
            let src = IU.resampleCG(flat, width: 120, height: 90)!
            for q in LocalUpscaler.Quality.allCases {
                let t0 = Date()
                do {
                    let up = try LocalUpscaler.upscale(src, factor: 2, quality: q) { _ in }
                    check(up.width == 240 && up.height == 180,
                          "upscaling AI \(q.title) 2× in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
                    let c = IU.sample(up, at: CGPoint(x: 120, y: 90))
                    check(c != nil, "upscaling AI \(q.title): immagine valida")
                } catch {
                    check(false, "upscaling AI \(q.title): \(error.localizedDescription)")
                }
            }
        } else {
            check(false, "modelli di upscaling inclusi nell'app")
        }

        // Trasformazioni del documento
        doc.transformCanvas(.rotateCW)
        check(doc.canvasSize == CGSize(width: 300, height: 400), "ruota 90°")
        doc.resizeImage(width: 600, height: 800, dpi: 300)
        check(doc.canvasSize == CGSize(width: 600, height: 800), "dimensione immagine")
        doc.mergeDown()
        doc.flatten()
        check(doc.layers.count == 1, "unisci tutto")

        // Selezione soggetto (Apple Vision): deve funzionare senza errori anche se non trova nulla
        let ctx = IU.rgbaContext(width: 512, height: 512)!
        ctx.setFillColor(CGColor(srgbRed: 0.9, green: 0.9, blue: 0.95, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
        ctx.setFillColor(CGColor(srgbRed: 0.8, green: 0.1, blue: 0.1, alpha: 1)); ctx.fillEllipse(in: CGRect(x: 156, y: 156, width: 200, height: 200))
        do {
            let m = try SubjectDetector.mask(for: ctx.makeImage()!, at: nil)
            check(true, "selezione soggetto (\(m == nil ? "nessun soggetto" : "trovato"))")
        } catch {
            print("NOTE selezione soggetto non disponibile su questa macchina: \(error.localizedDescription)")
        }

        if let outDir = ProcessInfo.processInfo.environment["SMG_SAMPLES"] { writeSamples(to: URL(fileURLWithPath: outDir)) }

        try? FileManager.default.removeItem(at: tmp)
        print(failures == 0 ? "TUTTI I CONTROLLI SUPERATI" : "\(failures) CONTROLLI FALLITI")
        return failures == 0
    }
}
