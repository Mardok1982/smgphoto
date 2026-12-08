import Foundation
import AppKit
import CryptoKit
import Network

/// "Sign in with ChatGPT" con utilizzo del piano (flusso per app open source e locali).
/// Nessuna API key: le richieste testuali e con immagini in ingresso usano l'abbonamento ChatGPT Plus/Pro.
/// Documentazione: https://developers.openai.com/siwc/token-sharing-open-source
@MainActor
final class ChatGPTAccount: ObservableObject {
    static let shared = ChatGPTAccount()

    static let authorizeURL = "https://auth.openai.com/api/accounts/authorize"
    static let tokenURL = "https://auth.openai.com/api/accounts/oauth/token"
    static let issuer = "https://auth.openai.com"
    static let resource = "https://api.openai.com/v1"
    static let scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    static let planScope = "chatgpt.tokens.use.direct"
    static let appName = "Foldoki Studio"
    static let modelKey = "chatGPTPlanModel"

    struct Credentials: Codable {
        var clientID: String
        var accessToken: String
        var refreshToken: String?
        var idToken: String?
        var expiry: Date
        var email: String?
        var scopes: String
    }

    @Published private(set) var credentials: Credentials?
    @Published private(set) var models: [String] = []
    @Published var signingIn = false

    var isSignedIn: Bool { credentials != nil }
    var planUsageEnabled: Bool { credentials?.scopes.split(separator: " ").contains(Substring(Self.planScope)) ?? false }
    var email: String? { credentials?.email }

    private init() {
        if let s = Keychain.get("chatgpt-oauth"), let d = s.data(using: .utf8) {
            credentials = try? JSONDecoder().decode(Credentials.self, from: d)
        }
    }

    // MARK: Identificativo dell'host (persistente, opaco)

    private var hostID: String {
        let key = "chatGPTHostID"
        if let v = UserDefaults.standard.string(forKey: key) { return v }
        let v = "urn:uuid:" + UUID().uuidString.lowercased()
        UserDefaults.standard.set(v, forKey: key)
        return v
    }

    /// Client ID rilasciato da OpenAI alla prima registrazione (riusato per gli accessi successivi).
    private var issuedClientID: String? {
        get { UserDefaults.standard.string(forKey: "chatGPTClientID") }
        set { UserDefaults.standard.set(newValue, forKey: "chatGPTClientID") }
    }

    private func save(_ c: Credentials?) {
        credentials = c
        if let c, let d = try? JSONEncoder().encode(c), let s = String(data: d, encoding: .utf8) {
            Keychain.set(s, for: "chatgpt-oauth")
        } else {
            Keychain.set("", for: "chatgpt-oauth")
        }
    }

    func signOut() {
        save(nil)
        models = []
    }

    // MARK: Accesso

    func signIn() async throws {
        signingIn = true
        defer { signingIn = false }

        let server = try LoopbackServer.start()
        defer { server.stop() }
        let redirectURI = "http://127.0.0.1:\(server.port)/auth/callback"

        let verifier = Self.randomURLSafe(48)
        let challenge = Self.base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.randomURLSafe(24)
        let nonce = Self.randomURLSafe(24)
        let previousClient = issuedClientID
        let clientForRequest = previousClient ?? "dynamic_agent_client"

        var comps = URLComponents(string: Self.authorizeURL)!
        var items = [
            URLQueryItem(name: "client_id", value: clientForRequest),
            URLQueryItem(name: "ext_agent_host_id", value: hostID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "resource", value: Self.resource),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "nonce", value: nonce),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge)
        ]
        if previousClient == nil {
            items.append(URLQueryItem(name: "agent_name_hint", value: Self.appName))
        } else {
            if let id = credentials?.idToken { items.append(URLQueryItem(name: "id_token_hint", value: id)) }
            if let e = credentials?.email { items.append(URLQueryItem(name: "login_hint", value: e)) }
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        comps.percentEncodedQuery = items.map { item in
            "\(item.name)=\((item.value ?? "").addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&")
        guard let url = comps.url else { throw AIError("Indirizzo di accesso non valido.") }
        NSWorkspace.shared.open(url)

        let params = try await server.waitForCallback(timeout: 300)
        guard params["state"] == state else { throw AIError("Accesso non valido (state diverso). Riprova.") }
        if let err = params["error"] {
            throw AIError(err == "access_denied" ? "Accesso annullato." : "Accesso non riuscito: \(err)")
        }
        guard let code = params["code"] else { throw AIError("OpenAI non ha restituito il codice di accesso.") }

        var clientID = previousClient ?? ""
        if let returned = params["client_id"], !returned.isEmpty, returned != "dynamic_agent_client" {
            if let prev = previousClient, prev != returned { throw AIError("Client ID inatteso: accesso rifiutato.") }
            clientID = returned
        }
        guard !clientID.isEmpty else { throw AIError("OpenAI non ha registrato l'app. Riprova.") }

        let tok = try await tokenRequest([
            "grant_type": "authorization_code",
            "client_id": clientID,
            "code": code,
            "code_verifier": verifier,
            "redirect_uri": redirectURI,
            "resource": Self.resource
        ])
        let claims = try validateIDToken(tok.idToken, clientID: clientID, nonce: nonce)
        issuedClientID = clientID
        save(Credentials(clientID: clientID, accessToken: tok.accessToken, refreshToken: tok.refreshToken,
                         idToken: tok.idToken, expiry: Date().addingTimeInterval(tok.expiresIn),
                         email: claims["email"] as? String, scopes: tok.scope))
        if !planUsageEnabled {
            throw AIError("Accesso fatto, ma non è stato concesso l'uso del piano ChatGPT. Serve un piano Plus o Pro e il consenso «usa il mio piano».")
        }
        try? await loadModels()
    }

    // MARK: Token

    private struct TokenResult {
        var accessToken: String
        var refreshToken: String?
        var idToken: String?
        var expiresIn: TimeInterval
        var scope: String
    }

    private func tokenRequest(_ form: [String: String]) async throws -> TokenResult {
        var req = URLRequest(url: URL(string: Self.tokenURL)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        req.httpBody = form.map { k, v in
            "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let access = json["access_token"] as? String else {
            let code = json["error"] as? String ?? "errore \((resp as? HTTPURLResponse)?.statusCode ?? 0)"
            throw TokenError(code: code, message: json["error_description"] as? String)
        }
        return TokenResult(accessToken: access,
                           refreshToken: json["refresh_token"] as? String,
                           idToken: json["id_token"] as? String,
                           expiresIn: (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600,
                           scope: json["scope"] as? String ?? "")
    }

    struct TokenError: LocalizedError {
        var code: String
        var message: String?
        var errorDescription: String? { "Accesso ChatGPT: \(message ?? code)" }
        var isTerminal: Bool {
            ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
             "refresh_token_invalidated", "refresh_token_reused"].contains(code)
        }
    }

    /// Token valido, rinnovato se scade a breve.
    func validAccessToken() async throws -> String {
        guard var c = credentials else { throw AIError("Non sei collegato a ChatGPT: vai in Impostazioni ▸ «Continua con ChatGPT».") }
        if c.expiry.timeIntervalSinceNow > 120 { return c.accessToken }
        guard let refresh = c.refreshToken else {
            signOut()
            throw AIError("La sessione ChatGPT è scaduta: accedi di nuovo dalle Impostazioni.")
        }
        do {
            let t = try await tokenRequest(["grant_type": "refresh_token", "client_id": c.clientID,
                                            "refresh_token": refresh, "resource": Self.resource])
            c.accessToken = t.accessToken
            c.refreshToken = t.refreshToken ?? c.refreshToken
            if let id = t.idToken { c.idToken = id }
            c.expiry = Date().addingTimeInterval(t.expiresIn)
            if !t.scope.isEmpty { c.scopes = t.scope }
            save(c)
            return c.accessToken
        } catch let e as TokenError where e.isTerminal {
            signOut()
            throw AIError("La sessione ChatGPT non è più valida: accedi di nuovo dalle Impostazioni.")
        }
    }

    /// Controlla emittente, destinatario, nonce e scadenza dell'ID token.
    /// (Il token arriva direttamente dall'endpoint di OpenAI su HTTPS.)
    private func validateIDToken(_ token: String?, clientID: String, nonce: String) throws -> [String: Any] {
        guard let token else { return [:] }
        let parts = token.split(separator: ".")
        guard parts.count >= 2, let payload = Self.base64urlDecode(String(parts[1])),
              let claims = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] else {
            throw AIError("ID token non leggibile.")
        }
        guard claims["iss"] as? String == Self.issuer else { throw AIError("ID token: emittente non valido.") }
        let aud = claims["aud"]
        let audOK = (aud as? String) == clientID || ((aud as? [String])?.contains(clientID) ?? false)
        guard audOK else { throw AIError("ID token: destinatario non valido.") }
        if let n = claims["nonce"] as? String, n != nonce { throw AIError("ID token: nonce non valido.") }
        if let exp = (claims["exp"] as? NSNumber)?.doubleValue, Date(timeIntervalSince1970: exp) < Date().addingTimeInterval(-300) {
            throw AIError("ID token scaduto.")
        }
        return claims
    }

    // MARK: Modelli e richieste

    var selectedModel: String {
        let v = UserDefaults.standard.string(forKey: Self.modelKey) ?? ""
        if !v.isEmpty { return v }
        return models.first ?? ""
    }

    func loadModels() async throws {
        let token = try await validAccessToken()
        var req = URLRequest(url: URL(string: Self.resource + "/models")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let list = json?["data"] as? [[String: Any]] ?? []
        models = list.compactMap { m in
            guard let id = m["id"] as? String else { return nil }
            if let vis = m["visibility"] as? String, vis != "list" { return nil }
            return id
        }
    }

    /// Richiesta all'API Responses usando il piano ChatGPT (store: false, stream: true).
    func respond(system: String?, text: String, image: CGImage?) async throws -> String {
        let token = try await validAccessToken()
        if selectedModel.isEmpty { try? await loadModels() }
        let model = selectedModel
        guard !model.isEmpty else { throw AIError("Nessun modello ChatGPT disponibile per questo account.") }

        var content: [[String: Any]] = [["type": "input_text", "text": text]]
        if let image, let jpg = IU.jpeg(IU.fit(image, maxDimension: 1568), quality: 0.85) {
            content.append(["type": "input_image", "image_url": "data:image/jpeg;base64," + jpg.base64EncodedString()])
        }
        var body: [String: Any] = ["model": model, "store": false, "stream": true,
                                   "input": [["role": "user", "content": content]]]
        if let system { body["instructions"] = system }

        var req = URLRequest(url: URL(string: Self.resource + "/responses")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 {
            var raw = ""
            for try await line in bytes.lines { raw += line }
            let json = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any]
            let err = json?["error"] as? [String: Any]
            throw Self.planError(code: err?["code"] as? String, message: err?["message"] as? String ?? json?["detail"] as? String,
                                 status: status)
        }

        var output = ""
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard payload != "[DONE]", let d = payload.data(using: .utf8),
                  let ev = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  let type = ev["type"] as? String else { continue }
            switch type {
            case "response.output_text.delta":
                output += ev["delta"] as? String ?? ""
            case "response.completed":
                if output.isEmpty, let r = ev["response"] as? [String: Any] { output = Self.extractText(r) }
                return output.trimmingCharacters(in: .whitespacesAndNewlines)
            case "response.failed":
                let err = (ev["response"] as? [String: Any])?["error"] as? [String: Any]
                throw Self.planError(code: err?["code"] as? String, message: err?["message"] as? String, status: 0)
            case "response.incomplete":
                if !output.isEmpty { return output }
                throw AIError("ChatGPT ha interrotto la risposta. Riprova.")
            case "error":
                throw Self.planError(code: ev["code"] as? String, message: ev["message"] as? String, status: 0)
            default:
                break
            }
        }
        if !output.isEmpty { return output }
        throw AIError("La risposta di ChatGPT si è interrotta. Riprova.")
    }

    private static func extractText(_ response: [String: Any]) -> String {
        let out = response["output"] as? [[String: Any]] ?? []
        return out.flatMap { ($0["content"] as? [[String: Any]]) ?? [] }
            .compactMap { $0["text"] as? String }
            .joined(separator: "\n")
    }

    private static func planError(code: String?, message: String?, status: Int) -> AIError {
        switch code {
        case "subscription_sharing_usage_limit_exceeded":
            return AIError("Hai raggiunto il limite d'uso del piano ChatGPT per Foldoki Studio. Controlla in ChatGPT ▸ Impostazioni ▸ Utilizzo.")
        case "subscription_sharing_user_not_eligible":
            return AIError("Il tuo account ChatGPT non può usare il piano in app esterne (serve Plus o Pro).")
        case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable":
            return AIError("ChatGPT non è raggiungibile in questo momento. Riprova tra poco.")
        case "subscription_sharing_unsupported_capability":
            return AIError("Questa funzione non è supportata con il piano ChatGPT: \(message ?? "")")
        default:
            return AIError("ChatGPT: \(message ?? code ?? "errore \(status)")")
        }
    }

    // MARK: Utilità

    static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func base64urlDecode(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }

    static func randomURLSafe(_ bytes: Int) -> String {
        var d = Data(count: bytes)
        d.withUnsafeMutableBytes { _ = SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!) }
        return base64url(d)
    }
}

/// Piccolo server HTTP su 127.0.0.1 per ricevere il ritorno dal browser dopo l'accesso.
final class LoopbackServer {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "smgphoto.loopback")
    private let lock = NSLock()
    private var continuation: CheckedContinuation<[String: String], Error>?
    private var finished = false
    let port: UInt16

    private init(listener: NWListener, port: UInt16) {
        self.listener = listener
        self.port = port
    }

    static func start() throws -> LoopbackServer {
        var lastError: Error?
        for p in [1455, 1456, 1457, 1458, 1459] as [UInt16] {
            do {
                let params = NWParameters.tcp
                params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: p)!)
                params.allowLocalEndpointReuse = true
                let l = try NWListener(using: params)
                let server = LoopbackServer(listener: l, port: p)
                try server.begin()
                return server
            } catch {
                lastError = error
            }
        }
        throw lastError ?? AIError("Impossibile aprire la porta locale per l'accesso.")
    }

    private func begin() throws {
        let ready = DispatchSemaphore(value: 0)
        var failure: Error?
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.signal()
            case .failed(let e): failure = e; ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
        listener.start(queue: queue)
        if ready.wait(timeout: .now() + 3) == .timedOut { listener.cancel(); throw AIError("Porta locale non disponibile.") }
        if let failure { listener.cancel(); throw failure }
    }

    func stop() {
        listener.cancel()
        finish(.failure(AIError("Accesso interrotto.")))
    }

    func waitForCallback(timeout: TimeInterval) async throws -> [String: String] {
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.finish(.failure(AIError("Tempo scaduto: l'accesso a ChatGPT non è stato completato.")))
        }
        return try await withCheckedThrowingContinuation { cont in
            lock.lock()
            if finished {
                lock.unlock()
                cont.resume(throwing: AIError("Accesso interrotto."))
                return
            }
            continuation = cont
            lock.unlock()
        }
    }

    private func finish(_ result: Result<[String: String], Error>) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(with: result)
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 32_768) { [weak self] data, _, _, _ in
            guard let self else { conn.cancel(); return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let firstLine = request.split(separator: "\r\n").first.map(String.init) ?? ""
            let parts = firstLine.split(separator: " ")
            let target = parts.count > 1 ? String(parts[1]) : ""
            guard target.hasPrefix("/auth/callback"), let comps = URLComponents(string: "http://127.0.0.1" + target) else {
                self.reply(conn, status: "404 Not Found", body: "")
                return
            }
            var params: [String: String] = [:]
            for item in comps.queryItems ?? [] { params[item.name] = item.value ?? "" }
            let ok = params["code"] != nil
            let html = """
            <html><head><meta charset="utf-8"><title>Foldoki Studio</title></head>
            <body style="font-family:-apple-system,sans-serif;background:#1e1e1e;color:#eee;text-align:center;padding-top:80px">
            <h1>\(ok ? "Collegato a ChatGPT ✓" : "Accesso non completato")</h1>
            <p>Puoi chiudere questa pagina e tornare a Foldoki Studio.</p></body></html>
            """
            self.reply(conn, status: "200 OK", body: html)
            self.finish(.success(params))
        }
    }

    private func reply(_ conn: NWConnection, status: String, body: String) {
        let b = Data(body.utf8)
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(b.count)\r\nConnection: close\r\n\r\n"
        conn.send(content: Data(head.utf8) + b, completion: .contentProcessed { _ in conn.cancel() })
    }
}
