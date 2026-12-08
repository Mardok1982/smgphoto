import Foundation
import CoreGraphics
import CoreImage
import Security
import Vision

// MARK: - Chiavi e impostazioni

enum Keychain {
    static let service = "com.smg.smgphoto"

    private static func base(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key]
    }

    static func set(_ value: String, for key: String) {
        SecItemDelete(base(key) as CFDictionary)
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        var add = base(key)
        add[kSecValueData as String] = Data(v.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        var q = base(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

enum AIConfig {
    static let openAIModelKey = "openAIImageModel"
    static let claudeModelKey = "claudeModel"
    static let defaultOpenAIModel = "gpt-image-2"
    static let defaultClaudeModel = "claude-sonnet-5-5"

    static var openAIKey: String { Keychain.get("openai") ?? "" }
    static var claudeKey: String { Keychain.get("claude") ?? "" }
    static var openAIModel: String {
        let v = UserDefaults.standard.string(forKey: openAIModelKey) ?? ""
        return v.isEmpty ? defaultOpenAIModel : v
    }
    /// Chi fa i compiti testuali (prompt, analisi, auto-regolazione): "auto", "chatgpt" o "claude".
    static let assistantKey = "assistantProvider"
    @MainActor static var useChatGPTPlan: Bool {
        let v = UserDefaults.standard.string(forKey: assistantKey) ?? "auto"
        switch v {
        case "chatgpt": return true
        case "claude": return false
        default: return ChatGPTAccount.shared.isSignedIn || claudeKey.isEmpty
        }
    }
    @MainActor static var assistantName: String { useChatGPTPlan ? "ChatGPT" : "Claude" }

    static var claudeModel: String {
        let v = UserDefaults.standard.string(forKey: claudeModelKey) ?? ""
        return v.isEmpty ? defaultClaudeModel : v
    }
}

struct AIError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

// MARK: - OpenAI (ChatGPT): generazione e modifica immagini

enum OpenAIClient {
    static let base = "https://api.openai.com/v1/images"

    private static func requireKey() throws -> String {
        let k = AIConfig.openAIKey
        guard !k.isEmpty else { throw AIError("Manca la chiave API di OpenAI: aprila in Foldoki Studio ▸ Impostazioni (⌘,).") }
        return k
    }

    static func generate(prompt: String, size: String, quality: String, transparent: Bool) async throws -> CGImage {
        let key = try requireKey()
        var req = URLRequest(url: URL(string: base + "/generations")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["model": AIConfig.openAIModel, "prompt": prompt, "size": size,
                                   "quality": quality, "n": 1]
        if transparent {
            body["background"] = "transparent"
            body["output_format"] = "png"
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        return try await parseImage(data, resp)
    }

    /// Modifica un'immagine. `mask`: PNG con trasparenza dove l'AI deve intervenire.
    static func edit(image: CGImage, mask: CGImage?, prompt: String, size: String, quality: String) async throws -> CGImage {
        let key = try requireKey()
        guard let imagePNG = IU.png(image) else { throw AIError("Impossibile preparare l'immagine.") }
        let boundary = "SMGPhoto-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        func file(_ name: String, _ filename: String, _ data: Data) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\nContent-Type: image/png\r\n\r\n".utf8))
            body.append(data)
            body.append(Data("\r\n".utf8))
        }
        field("model", AIConfig.openAIModel)
        field("prompt", prompt)
        field("size", size)
        field("quality", quality)
        field("n", "1")
        file("image", "image.png", imagePNG)
        if let mask, let maskPNG = IU.png(mask) { file("mask", "mask.png", maskPNG) }
        body.append(Data("--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: URL(string: base + "/edits")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        let (data, resp) = try await URLSession.shared.data(for: req)
        return try await parseImage(data, resp)
    }

    private static func parseImage(_ data: Data, _ resp: URLResponse) async throws -> CGImage {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let msg = (json?["error"] as? [String: Any])?["message"] as? String ?? "errore \(http.statusCode)"
            throw AIError("OpenAI: \(msg)")
        }
        guard let first = (json?["data"] as? [[String: Any]])?.first else { throw AIError("OpenAI non ha restituito immagini.") }
        if let b64 = first["b64_json"] as? String, let d = Data(base64Encoded: b64), let img = IU.loadImage(data: d) {
            return img
        }
        if let s = first["url"] as? String, let u = URL(string: s) {
            let (d, _) = try await URLSession.shared.data(from: u)
            if let img = IU.loadImage(data: d) { return img }
        }
        throw AIError("Risposta di OpenAI non leggibile.")
    }
}

// MARK: - Anthropic (Claude): prompt, analisi, auto-regolazione

enum ClaudeClient {
    /// Invia al servizio scelto: piano ChatGPT (senza API key) oppure API di Claude.
    static func send(system: String?, text: String, image: CGImage? = nil, maxTokens: Int = 1500) async throws -> String {
        if await AIConfig.useChatGPTPlan {
            return try await ChatGPTAccount.shared.respond(system: system, text: text, image: image)
        }
        let key = AIConfig.claudeKey
        guard !key.isEmpty else { throw AIError("Collega ChatGPT oppure inserisci la chiave di Claude in Foldoki Studio ▸ Impostazioni (⌘,).") }
        var content: [[String: Any]] = []
        if let image, let jpg = IU.jpeg(IU.fit(image, maxDimension: 1568), quality: 0.85) {
            content.append(["type": "image",
                            "source": ["type": "base64", "media_type": "image/jpeg", "data": jpg.base64EncodedString()]])
        }
        content.append(["type": "text", "text": text])
        var body: [String: Any] = ["model": AIConfig.claudeModel, "max_tokens": maxTokens,
                                   "messages": [["role": "user", "content": content]]]
        if let system { body["system"] = system }

        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let msg = (json?["error"] as? [String: Any])?["message"] as? String ?? "errore \(http.statusCode)"
            throw AIError("Claude: \(msg)")
        }
        let blocks = json?["content"] as? [[String: Any]] ?? []
        let text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
        guard !text.isEmpty else { throw AIError("Claude non ha risposto.") }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func improvePrompt(_ prompt: String, forFill: Bool) async throws -> String {
        let system = """
        Sei un esperto di prompt per generatori di immagini (GPT Image). Riscrivi il prompt dell'utente \
        in modo più chiaro e ricco di dettagli visivi utili (soggetto, composizione, luce, stile, obiettivo, colori), \
        senza cambiarne l'intenzione. \(forFill ? "Il prompt serve a riempire un'area selezionata di una foto esistente: deve integrarsi con il resto della scena." : "")
        Rispondi SOLO con il prompt finale, nella stessa lingua dell'utente, senza virgolette né commenti.
        """
        return try await send(system: system, text: prompt, maxTokens: 600)
    }

    static func analyze(_ image: CGImage) async throws -> String {
        let system = "Sei un fotoritoccatore professionista e rispondi in italiano, in modo conciso e pratico."
        let text = """
        Analizza questa immagine: descrivi in breve cosa contiene, poi indica i problemi tecnici \
        (esposizione, colore, contrasto, nitidezza, composizione) e suggerisci 3–5 interventi concreti \
        da fare in SMGPhoto (regolazioni, ritaglio, selezione del soggetto, riempimento generativo).
        """
        return try await send(system: system, text: text, image: image)
    }

    /// Chiede a Claude valori di regolazione e li converte in impostazioni del livello.
    static func autoAdjust(_ image: CGImage, current: AdjustmentSettings) async throws -> AdjustmentSettings {
        let text = """
        Guarda la foto e proponi una correzione equilibrata e naturale. Rispondi SOLO con un oggetto JSON \
        con queste chiavi numeriche (usa 0 o il valore neutro se non serve):
        exposure (da -1 a 1, neutro 0), contrast (da 0.8 a 1.3, neutro 1), saturation (da 0.7 a 1.4, neutro 1), \
        vibrance (da -0.5 a 0.5, neutro 0), temperature (da -50 a 50, positivo = più caldo, neutro 0), \
        tint (da -30 a 30, neutro 0), highlights (da -0.6 a 0, neutro 0), shadows (da 0 a 0.6, neutro 0), \
        sharpen (da 0 a 0.8, neutro 0).
        """
        let answer = try await send(system: "Rispondi esclusivamente con JSON valido.", text: text, image: image, maxTokens: 300)
        guard let s = answer.firstIndex(of: "{"), let e = answer.lastIndex(of: "}"),
              let d = String(answer[s...e]).data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
            throw AIError("L'assistente ha risposto in un formato inatteso.")
        }
        func v(_ k: String, _ lo: Double, _ hi: Double, _ def: Double) -> Double {
            guard let n = obj[k] as? NSNumber else { return def }
            return min(hi, max(lo, n.doubleValue))
        }
        var out = current
        out.exposure = v("exposure", -1, 1, 0)
        out.contrast = v("contrast", 0.8, 1.3, 1)
        out.saturation = v("saturation", 0.7, 1.4, 1)
        out.vibrance = v("vibrance", -0.5, 0.5, 0)
        out.temperature = v("temperature", -50, 50, 0)
        out.tint = v("tint", -30, 30, 0)
        out.highlights = v("highlights", -0.6, 0, 0)
        out.shadows = v("shadows", 0, 0.6, 0)
        out.sharpen = v("sharpen", 0, 0.8, 0)
        return out
    }
}

// MARK: - Apple Vision: selezione del soggetto (sul Mac, gratis, offline)

enum SubjectDetector {
    /// - Parameter point: punto normalizzato (0…1, origine in basso a sinistra) oppure nil per tutti i soggetti.
    /// - Returns: maschera grigia grande quanto l'immagine, oppure nil se non c'è un soggetto.
    static func mask(for image: CGImage, at point: CGPoint?) throws -> CGImage? {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let req = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([req])
        guard let obs = req.results?.first else { return nil }
        var instances = obs.allInstances
        if let p = point {
            let label = instanceLabel(obs.instanceMask, at: p)
            guard label > 0 else { return nil }
            instances = IndexSet(integer: label)
        }
        guard !instances.isEmpty else { return nil }
        let buffer = try obs.generateScaledMaskForImage(forInstances: instances, from: handler)
        let ci = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
        guard let m = IU.renderMask(ci, rect: ci.extent) else { return nil }
        if m.width != image.width || m.height != image.height {
            return IU.resampleMask(m, width: image.width, height: image.height)
        }
        return m
    }

    private static func instanceLabel(_ buf: CVPixelBuffer, at p: CGPoint) -> Int {
        CVPixelBufferLockBaseAddress(buf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        let w = CVPixelBufferGetWidth(buf), h = CVPixelBufferGetHeight(buf)
        let bpr = CVPixelBufferGetBytesPerRow(buf)
        guard let base = CVPixelBufferGetBaseAddress(buf), w > 0, h > 0 else { return 0 }
        let cx = min(w - 1, max(0, Int(p.x * CGFloat(w))))
        let cy = min(h - 1, max(0, Int((1 - p.y) * CGFloat(h))))
        // Cerca anche nei dintorni, così un clic sul bordo funziona lo stesso.
        for r in [0, 2, 5, 9] {
            for dy in stride(from: -r, through: r, by: max(1, r)) {
                for dx in stride(from: -r, through: r, by: max(1, r)) {
                    let x = min(w - 1, max(0, cx + dx)), y = min(h - 1, max(0, cy + dy))
                    let v = base.load(fromByteOffset: y * bpr + x, as: UInt8.self)
                    if v > 0 { return Int(v) }
                }
            }
        }
        return 0
    }
}
