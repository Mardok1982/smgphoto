import SwiftUI

struct SettingsView: View {
    @State private var openAIKey = Keychain.get("openai") ?? ""
    @State private var claudeKey = Keychain.get("claude") ?? ""
    @AppStorage(AIConfig.openAIModelKey) private var openAIModel = AIConfig.defaultOpenAIModel
    @AppStorage(AIConfig.claudeModelKey) private var claudeModel = AIConfig.defaultClaudeModel
    @State private var saved = false

    var body: some View {
        Form {
            Section("ChatGPT · OpenAI") {
                SecureField("Chiave API", text: $openAIKey)
                TextField("Modello immagini", text: $openAIModel)
                Text("Usato per: generare immagini, riempimento generativo, upscaling AI. Alcuni account OpenAI devono verificare l'organizzazione prima di usare i modelli GPT Image.")
                    .font(.caption).foregroundStyle(.secondary)
                Link("Crea una chiave OpenAI", destination: URL(string: "https://platform.openai.com/api-keys")!)
            }
            Section("Claude · Anthropic") {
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
        .frame(width: 540, height: 470)
        .onChange(of: openAIKey) { _, _ in saved = false }
        .onChange(of: claudeKey) { _, _ in saved = false }
    }
}
