import SwiftUI

struct SettingsView: View {
    @State private var openAIKey = Keychain.get("openai") ?? ""
    @State private var claudeKey = Keychain.get("claude") ?? ""
    @AppStorage(AIConfig.openAIModelKey) private var openAIModel = AIConfig.defaultOpenAIModel
    @AppStorage(AIConfig.claudeModelKey) private var claudeModel = AIConfig.defaultClaudeModel
    @AppStorage(AIConfig.assistantKey) private var assistant = "auto"
    @State private var saved = false

    var body: some View {
        Form {
            ChatGPTPlanSection()
            LocalModelSection()
            Section("Chi fa prompt, analisi e auto-regolazione") {
                Picker("Assistente", selection: $assistant) {
                    Text("Automatico (ChatGPT se collegato)").tag("auto")
                    Text("ChatGPT · abbonamento").tag("chatgpt")
                    Text("Claude · API").tag("claude")
                }
            }
            Section("ChatGPT · API OpenAI (a consumo, per creare immagini)") {
                SecureField("Chiave API", text: $openAIKey)
                TextField("Modello immagini", text: $openAIModel)
                Text("Usato per: generare immagini, riempimento generativo, upscaling AI. Alcuni account OpenAI devono verificare l'organizzazione prima di usare i modelli GPT Image.")
                    .font(.caption).foregroundStyle(.secondary)
                Link("Crea una chiave OpenAI", destination: URL(string: "https://platform.openai.com/api-keys")!)
            }
            Section("Claude · API Anthropic (a consumo)") {
                SecureField("Chiave API", text: $claudeKey)
                TextField("Modello", text: $claudeModel)
                Text("Usato per: migliorare i prompt, analizzare l'immagine, auto-regolazione.")
                    .font(.caption).foregroundStyle(.secondary)
                Link("Crea una chiave Anthropic", destination: URL(string: "https://console.anthropic.com/settings/keys")!)
            }
            Section {
                HStack {
                    Text("Le chiavi sono salvate nel Portachiavi del Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if saved { Label("Salvate", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    Button("Salva") {
                        Keychain.set(openAIKey, for: "openai")
                        Keychain.set(claudeKey, for: "claude")
                        saved = true
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 640)
        .onChange(of: openAIKey) { _, _ in saved = false }
        .onChange(of: claudeKey) { _, _ in saved = false }
    }
}

/// Collegamento al piano ChatGPT senza API key ("Sign in with ChatGPT").
struct ChatGPTPlanSection: View {
    @ObservedObject private var account = ChatGPTAccount.shared
    @AppStorage(ChatGPTAccount.modelKey) private var model = ""
    @State private var error: String?

    var body: some View {
        Section("ChatGPT · il tuo abbonamento (senza API key)") {
            if let c = account.credentials {
                HStack {
                    Label("Collegato\(c.email.map { " come " + $0 } ?? "")", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    Spacer()
                    Button("Disconnetti") { account.signOut() }
                }
                if !account.planUsageEnabled {
                    Text("Uso del piano non concesso: serve ChatGPT Plus o Pro. Ricollegati e accetta «usa il mio piano».")
                        .font(.caption).foregroundStyle(.orange)
                }
                Picker("Modello", selection: $model) {
                    Text("Automatico").tag("")
                    ForEach(account.models, id: \.self) { Text($0).tag($0) }
                }
                Button("Aggiorna elenco modelli") { Task { try? await account.loadModels() } }
            } else {
                Button {
                    error = nil
                    Task {
                        do { try await account.signIn() } catch { self.error = error.localizedDescription }
                    }
                } label: {
                    Label(account.signingIn ? "In attesa del browser…" : "Continua con ChatGPT", systemImage: "person.crop.circle.badge.checkmark")
                }
                .disabled(account.signingIn)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            Text("Nessuna API key: l'uso rientra nei limiti del tuo piano Plus o Pro. Vale per migliorare i prompt, analizzare l'immagine e l'auto-regolazione. OpenAI non permette di generare o modificare immagini con l'abbonamento in questa modalità: per quello usa «Genera nel web» nel pannello AI, oppure le API.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task { if account.isSignedIn && account.models.isEmpty { try? await account.loadModels() } }
    }
}

struct LocalModelSection: View {
    @ObservedObject private var local = LocalGenerator.shared

    var body: some View {
        Section("Generazione sul Mac (Stable Diffusion)") {
            switch local.state {
            case .ready:
                HStack {
                    Label("Modello installato (\(local.sizeOnDisk))", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Spacer()
                    Button("Elimina modello") { local.remove() }
                }
            case .downloading(let f):
                ProgressView(value: f) { Text("Download… \(Int(f * 100))%") }
            case .installing:
                Text("Installazione…")
            default:
                HStack {
                    Text("Modello non installato (\(LocalGenerator.downloadSizeLabel)).")
                    Spacer()
                    Button("Scarica") { local.download() }
                }
            }
        }
    }
}
