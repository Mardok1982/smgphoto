import Foundation
import AppKit
import CoreML
import CoreGraphics
import StableDiffusion
#if canImport(ImagePlayground)
import ImagePlayground
#endif

/// Generazione di immagini sul Mac, senza internet e senza ChatGPT:
/// - Stable Diffusion 1.5 (versione Core ML compressa da Apple), scaricato una volta;
/// - Image Playground di Apple (Apple Intelligence), già presente nel sistema.
@MainActor
final class LocalGenerator: ObservableObject {
    static let shared = LocalGenerator()

    enum State: Equatable {
        case notInstalled
        case downloading(Double)
        case installing
        case ready
        case failed(String)
    }

    @Published private(set) var state: State = .notInstalled

    static let modelURL = URL(string: "https://huggingface.co/apple/coreml-stable-diffusion-v1-5-palettized/resolve/main/coreml-stable-diffusion-v1-5-palettized_split_einsum_v2_compiled.zip")!
    static let downloadSizeLabel = "1,6 GB"
    static let licenseURL = URL(string: "https://huggingface.co/spaces/CompVis/stable-diffusion-license")!

    private var task: URLSessionDownloadTask?
    private var timer: Timer?

    var modelsDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Foldoki/Models", isDirectory: true)
    }
    var installDir: URL { modelsDir.appendingPathComponent("sd15", isDirectory: true) }

    private init() { refresh() }

    func refresh() {
        if case .downloading = state { return }
        state = resourceDir() != nil ? .ready : .notInstalled
    }

    /// Cartella con i modelli compilati (quella che contiene TextEncoder.mlmodelc).
    func resourceDir() -> URL? {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: installDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        for case let url as URL in en where url.lastPathComponent == "TextEncoder.mlmodelc" {
            let dir = url.deletingLastPathComponent()
            if fm.fileExists(atPath: dir.appendingPathComponent("vocab.json").path) { return dir }
        }
        return nil
    }

    var sizeOnDisk: String {
        guard let en = FileManager.default.enumerator(at: installDir, includingPropertiesForKeys: [.fileSizeKey]) else { return "" }
        var total: Int64 = 0
        for case let u as URL in en { total += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    // MARK: Download e installazione

    func download() {
        if case .downloading = state { return }
        state = .downloading(0)
        let t = URLSession.shared.downloadTask(with: Self.modelURL) { [weak self] tmp, response, error in
            // Il file temporaneo va spostato subito, prima che il sistema lo cancelli.
            var kept: URL?
            if let tmp {
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent("foldoki-sd15-\(UUID().uuidString).zip")
                try? FileManager.default.moveItem(at: tmp, to: dest)
                kept = dest
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let message = error?.localizedDescription
            Task { @MainActor in
                self?.finishDownload(zip: kept, status: status, error: message)
            }
        }
        task = t
        t.resume()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let t = self.task, case .downloading = self.state else { return }
                self.state = .downloading(t.progress.fractionCompleted)
            }
        }
    }

    func cancelDownload() {
        task?.cancel()
        task = nil
        timer?.invalidate()
        state = .notInstalled
    }

    private func finishDownload(zip: URL?, status: Int, error: String?) {
        timer?.invalidate()
        task = nil
        if let error {
            state = error.contains("cancel") || error.contains("annull") ? .notInstalled : .failed("Download non riuscito: \(error)")
            return
        }
        guard let zip, (200..<300).contains(status) else {
            state = .failed("Download non riuscito (errore \(status)).")
            return
        }
        state = .installing
        let dest = installDir
        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            try? fm.removeItem(at: dest)
            try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-x", "-k", zip.path, dest.path]
            var ok = false
            do {
                try p.run()
                p.waitUntilExit()
                ok = p.terminationStatus == 0
            } catch {}
            try? fm.removeItem(at: zip)
            await MainActor.run {
                if ok, self.resourceDir() != nil {
                    self.state = .ready
                } else {
                    self.state = .failed("Installazione del modello non riuscita: riprova.")
                }
            }
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: installDir)
        Self.dropPipeline()
        state = .notInstalled
    }

    // MARK: Generazione con Stable Diffusion

    private nonisolated(unsafe) static var cachedPipeline: (url: URL, pipe: StableDiffusionPipeline)?
    private static let pipeLock = NSLock()

    nonisolated static func dropPipeline() {
        pipeLock.lock(); defer { pipeLock.unlock() }
        cachedPipeline = nil
    }

    private nonisolated static func pipeline(at url: URL) throws -> StableDiffusionPipeline {
        pipeLock.lock(); defer { pipeLock.unlock() }
        if let c = cachedPipeline, c.url == url { return c.pipe }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        // reduceMemory: carica i modelli uno alla volta (necessario con 8 GB di memoria).
        let pipe = try StableDiffusionPipeline(resourcesAt: url, controlNet: [], configuration: config,
                                               disableSafety: false, reduceMemory: true)
        cachedPipeline = (url, pipe)
        return pipe
    }

    /// Genera un'immagine 512×512. `start` (facoltativa) è l'immagine di partenza (stessa misura).
    nonisolated static func generate(resources: URL, prompt: String, negative: String, steps: Int, guidance: Double,
                                     seed: UInt32, start: CGImage?, strength: Double,
                                     progress: @escaping (Int, Int) -> Bool) throws -> CGImage {
        let pipe = try pipeline(at: resources)
        try pipe.loadResources()
        var c = StableDiffusionPipeline.Configuration(prompt: prompt)
        c.negativePrompt = negative
        c.stepCount = steps
        c.guidanceScale = Float(guidance)
        c.seed = seed
        c.schedulerType = .dpmSolverMultistepScheduler
        if let start {
            c.startingImage = start
            c.strength = Float(min(0.95, max(0.1, strength)))
        }
        let images = try pipe.generateImages(configuration: c) { p in progress(p.step, p.stepCount) }
        guard let first = images.first, let img = first else {
            throw AIError("Nessuna immagine: il filtro di sicurezza del modello l'ha bloccata, oppure la generazione è stata annullata.")
        }
        return img
    }
}

// MARK: - Image Playground (Apple Intelligence)

enum PlaygroundStyleChoice: String, CaseIterable, Identifiable {
    case illustration, animation, sketch
    var id: String { rawValue }
    var title: String {
        switch self {
        case .illustration: "Illustrazione"
        case .animation: "Animazione 3D"
        case .sketch: "Schizzo"
        }
    }
}

enum PlaygroundGenerator {
    static var isSupportedOS: Bool {
        if #available(macOS 15.4, *) { return true }
        return false
    }

    static func generate(prompt: String, style: PlaygroundStyleChoice) async throws -> CGImage {
        #if canImport(ImagePlayground)
        if #available(macOS 15.4, *) {
            do {
                let creator = try await ImageCreator()
                let wanted: ImagePlaygroundStyle
                switch style {
                case .illustration: wanted = .illustration
                case .animation: wanted = .animation
                case .sketch: wanted = .sketch
                }
                let styleToUse = creator.availableStyles.contains(wanted) ? wanted : (creator.availableStyles.first ?? wanted)
                for try await created in creator.images(for: [.text(prompt)], style: styleToUse, limit: 1) {
                    return created.cgImage
                }
                throw AIError("Image Playground non ha restituito immagini.")
            } catch let e as ImageCreator.Error {
                switch e {
                case .notSupported:
                    throw AIError("Image Playground non è disponibile su questo Mac: serve Apple Intelligence attivo (Impostazioni di Sistema ▸ Apple Intelligence e Siri).")
                default:
                    throw AIError("Image Playground: \(e.localizedDescription)")
                }
            }
        }
        #endif
        throw AIError("Image Playground richiede macOS 15.4 o successivo con Apple Intelligence.")
    }
}
