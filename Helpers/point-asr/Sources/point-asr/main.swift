// point-asr: transcribes recordings with NVIDIA's Parakeet TDT 0.6B v3 (on-device, CoreML via
// FluidAudio), then boosts your vocabulary with a small CTC keyword spotter: a listed term
// replaces what was heard only when the audio backs it up better.
//
// Protocol: one JSON object per line on stdin, one per line on stdout, in order.
//   → {"wav": "/path/clip.wav", "vocab": "/path/asr-vocab.txt"}      vocab optional
//   ← {"text": "...", "ms": 180}  or  {"error": "..."}
// The first line out is {"ready": true} once the models are loaded (downloaded on first run,
// about 600 MB, to ~/Library/Application Support/FluidAudio).
//
// Vocabulary file: one term per line, optionally "Term: misheard, other misheard"; # comments.

import FluidAudio
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

func reply(_ obj: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: obj),
          let line = String(data: data, encoding: .utf8) else { return }
    print(line)
}

struct Vocab {
    let path: String
    let modified: Date
    let context: CustomVocabularyContext
    let rescorer: VocabularyRescorer
}

final class Engine {
    let manager: AsrManager
    let models: AsrModels
    let ctcModels: CtcModels
    let tokenizer: CtcTokenizer
    let spotter: CtcKeywordSpotter
    var vocab: Vocab?

    init() async throws {
        models = try await AsrModels.downloadAndLoad(version: .v3)
        manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        ctcModels = try await CtcModels.downloadAndLoad(variant: .ctc110m)
        tokenizer = try await CtcTokenizer.load(from: CtcModels.defaultCacheDirectory(for: .ctc110m))
        spotter = CtcKeywordSpotter(models: ctcModels, blankId: ctcModels.vocabulary.count)
    }

    /// The vocabulary at `path`, reloaded only when the file changes. Nil if it's missing or empty.
    func loadVocab(_ path: String) async -> Vocab? {
        let modified = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? nil
        guard let modified else { return nil }
        if let v = vocab, v.path == path, v.modified == modified { return v }
        do {
            let loaded = try CustomVocabularyContext.loadFromSimpleFormat(from: URL(fileURLWithPath: path))
            let terms = loaded.terms.compactMap { t -> CustomVocabularyTerm? in
                let ids = tokenizer.encode(t.text)
                return ids.isEmpty ? nil : CustomVocabularyTerm(
                    text: t.text, weight: t.weight, aliases: t.aliases, ctcTokenIds: ids, minSimilarity: t.minSimilarity)
            }
            let ctx = CustomVocabularyContext(
                terms: terms, alpha: loaded.alpha, minCtcScore: loaded.minCtcScore,
                minSimilarity: loaded.minSimilarity, minCombinedConfidence: loaded.minCombinedConfidence,
                minTermLength: loaded.minTermLength)
            guard !ctx.terms.isEmpty else { vocab = nil; return nil }
            let rescorer = try await VocabularyRescorer.create(
                spotter: spotter, vocabulary: ctx, config: .default,
                ctcModelDirectory: CtcModels.defaultCacheDirectory(for: ctcModels.variant))
            vocab = Vocab(path: path, modified: modified, context: ctx, rescorer: rescorer)
            return vocab
        } catch {
            FileHandle.standardError.write("point-asr: vocab \(path): \(error)\n".data(using: .utf8)!)
            return nil
        }
    }

    func transcribe(wav: String, vocabPath: String?) async throws -> String {
        try await manager.loadModels(models)   // references only; the manager drops them after each run
        let samples = try AudioConverter().resampleAudioFile(URL(fileURLWithPath: wav))
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(samples, decoderState: &state, language: .english)
        guard let vocabPath, let v = await loadVocab(vocabPath),
              let timings = result.tokenTimings, !timings.isEmpty else { return result.text }

        let spot = try await spotter.spotKeywordsWithLogProbs(
            audioSamples: samples, customVocabulary: v.context, minScore: nil)
        guard !spot.logProbs.isEmpty else { return result.text }
        // FluidAudio's defaults for a vocabulary this size (what its CLI uses).
        let size = ContextBiasingConstants.rescorerConfig(forVocabSize: v.context.terms.count)
        let cbw = size.cbw, minSimilarity = max(size.minSimilarity, v.context.minSimilarity)
        let margin = ContextBiasingConstants.defaultMarginSeconds
        let out = v.rescorer.ctcTokenRescore(
            transcript: result.text, tokenTimings: timings, logProbs: spot.logProbs,
            frameDuration: spot.frameDuration, cbw: cbw, marginSeconds: margin, minSimilarity: minSimilarity)
        return out.wasModified ? out.text : result.text
    }
}

let engine: Engine
do {
    engine = try await Engine()
} catch {
    reply(["error": "models failed to load: \(error)"])
    exit(1)
}
reply(["ready": true])

for try await line in FileHandle.standardInput.bytes.lines {
    guard let data = line.data(using: .utf8),
          let req = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let wav = req["wav"] as? String else {
        reply(["error": "bad request"])
        continue
    }
    let start = Date()
    do {
        let text = try await engine.transcribe(wav: wav, vocabPath: req["vocab"] as? String)
        reply(["text": text, "ms": Int(Date().timeIntervalSince(start) * 1000)])
    } catch {
        reply(["error": "\(error)"])
    }
}
