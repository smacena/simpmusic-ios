import Foundation

/// The current song's lyrics, loaded once per song and shared by the player (the single line
/// shown above the title, as in SimpMusic) and the full lyrics screen.
@MainActor
final class LyricsStore: ObservableObject {
    static let shared = LyricsStore()
    @Published private(set) var lines: [LyricLine]?
    @Published private(set) var trackId: String?
    @Published private(set) var source: LyricsSource?
    /// Translated lines keyed by their time, when a community translation exists.
    @Published private(set) var translation: [Double: String] = [:]
    /// Unsynced lines have no time to match by, so their translation goes by line.
    @Published private(set) var translationById: [Int: String] = [:]
    /// The translation came from the AI (the AI badge beside the source).
    @Published private(set) var translationIsAI = false
    /// Voting on what SimpMusic Lyrics served (VoteData): nil when it did not serve it.
    @Published private(set) var lyricsVote: LyricsVote?
    @Published private(set) var translationVote: LyricsVote?
    /// A short message, as the Kotlin version's toast.
    @Published var toast: String?
    var canVote: Bool { lyricsVote != nil || translationVote != nil }

    func vote(translation: Bool, upvote: Bool) {
        guard let current = translation ? translationVote : lyricsVote, current.state != .loading else { return }
        set(translation, current.with(.loading))
        Task {
            do {
                if translation { try await SimpMusicLyricsAPI.voteTranslation(id: current.id, upvote: upvote) }
                else { try await SimpMusicLyricsAPI.vote(id: current.id, upvote: upvote) }
                var done = current.with(.success(upvote: upvote))
                done.vote += upvote ? 1 : -1
                set(translation, done)
                toast = "Obrigado por votar nessa letra!"
            } catch {
                set(translation, current.with(.error(error.localizedDescription)))
            }
        }
    }

    private func set(_ translation: Bool, _ value: LyricsVote) {
        if translation { translationVote = value } else { lyricsVote = value }
    }

    static var translateEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "lyrics.translate") }
        set { UserDefaults.standard.set(newValue, forKey: "lyrics.translate") }
    }
    private var task: Task<Void, Never>?

    func load(for track: Track?, duration: Double) {
        guard let track, track.id != trackId else { return }
        trackId = track.id
        lines = nil
        source = nil
        translation = [:]
        translationById = [:]
        translationIsAI = false
        lyricsVote = nil
        translationVote = nil
        task?.cancel()
        task = Task {
            let result = await Lyrics.fetch(for: track, duration: duration)
            guard !Task.isCancelled, self.trackId == track.id else { return }
            self.lines = result?.lines ?? []
            self.source = result?.source
            if result?.source == .simpmusic, let meta = SimpMusicLyricsAPI.lyricsMeta[track.id] {
                self.lyricsVote = LyricsVote(id: meta.id, vote: meta.vote)
            }
            // Lyrics found elsewhere go to SimpMusic Lyrics when the user agreed to help build it.
            if let result, result.source != .simpmusic, SimpMusicLyricsAPI.helpBuild {
                let lines = result.lines
                Task.detached {
                    do { try await SimpMusicLyricsAPI.insert(track: track, duration: Int(duration), lines: lines) }
                    catch { AppLog.w("SimpMusicLyrics", "Insert lyrics error: \(error.localizedDescription)") }
                }
            }
            let language = UserDefaults.standard.string(forKey: "lyrics.translateLang").flatMap({ $0.isEmpty ? nil : $0 })
                ?? Locale.current.language.languageCode?.identifier ?? "en"
            if Self.translateEnabled, let translated = await Lyrics.translation(videoId: track.id, language: language) {
                guard self.trackId == track.id else { return }
                self.apply(translated)
                if let meta = SimpMusicLyricsAPI.translationMeta[track.id] { self.translationVote = LyricsVote(id: meta.id, vote: meta.vote) }
                return
            }
            // No community translation: the AI translates, once per song and language (getAITranslationLyrics).
            guard AIService.useTranslation, !AIService.apiKey.isEmpty, let lines = result?.lines, !lines.isEmpty else { return }
            if let saved = AIService.saved(videoId: track.id, language: language) {
                self.apply(saved); self.translationIsAI = true
                return
            }
            do {
                let translated = try await AIService.translate(lines, to: language)
                guard self.trackId == track.id else { return }
                AIService.save(translated, videoId: track.id, language: language)
                self.apply(translated); self.translationIsAI = true
                if SimpMusicLyricsAPI.helpBuild {
                    Task.detached {
                        do { try await SimpMusicLyricsAPI.insertTranslation(videoId: track.id, lines: translated, language: language) }
                        catch { AppLog.w("SimpMusicLyrics", "Insert translated lyrics error: \(error.localizedDescription)") }
                    }
                }
            } catch {
                AppLog.w("AI", "Get AI Translate Lyrics Error: \(error.localizedDescription)")
            }
        }
    }

    private func apply(_ translated: [LyricLine]) {
        var map: [Double: String] = [:]
        var byId: [Int: String] = [:]
        for line in translated {
            if line.time >= 0 { map[(line.time * 10).rounded() / 10] = line.text } else { byId[line.id] = line.text }
        }
        translation = map
        translationById = byId
    }

    /// The translation of [line], matched by timestamp (to the tenth of a second).
    func translated(_ line: LyricLine) -> String? {
        guard line.time >= 0 else { return translationById[line.id] }
        return translation[(line.time * 10).rounded() / 10]
    }

    var isSynced: Bool { lines?.first.map { $0.time >= 0 } ?? false }

    /// Bluetooth delay compensation (ms, positive = lyrics later), applied when reading only.
    static var offsetMs: Int {
        get { UserDefaults.standard.integer(forKey: "lyrics.offsetMs") }
        set { UserDefaults.standard.set(newValue, forKey: "lyrics.offsetMs") }
    }

    func currentIndex(at position: Double) -> Int? {
        guard let lines, isSynced else { return nil }
        let heard = position - Double(Self.offsetMs) / 1000
        return lines.lastIndex { $0.time <= heard }
    }

    /// Forces a reload (after changing the preferred source).
    func reload(for track: Track?, duration: Double) {
        trackId = nil
        load(for: track, duration: duration)
    }
}

/// VoteData / VoteState of SharedViewModel.
struct LyricsVote: Equatable {
    enum State: Equatable { case idle, loading, success(upvote: Bool), error(String) }
    let id: String
    var vote: Int
    var state: State = .idle
    func with(_ s: State) -> LyricsVote { var v = self; v.state = s; return v }
}
