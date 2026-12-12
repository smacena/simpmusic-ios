import CommonCrypto
import Foundation

/// The writes of SimpMusic Lyrics (SimpMusicLyricsClient.kt / SimpMusicLyrics.kt): insert lyrics,
/// insert a translation, and vote either up or down. Every write carries X-Timestamp and X-HMAC,
/// HMAC-SHA256 of "<timestamp><uri>" under the public key the original ships.
enum SimpMusicLyricsAPI {
    private static let base = "https://api-lyrics.simpmusic.org/v1"
    private static let key = "simpmusic-lyrics"

    /// The id and vote count of the lyrics / translation SimpMusic Lyrics served, by videoId.
    nonisolated(unsafe) static var lyricsMeta: [String: (id: String, vote: Int)] = [:]
    nonisolated(unsafe) static var translationMeta: [String: (id: String, vote: Int)] = [:]

    /// Whether lyrics found elsewhere are sent to the database (HELP_BUILD_LYRICS_DATABASE).
    static var helpBuild: Bool {
        get { UserDefaults.standard.bool(forKey: "lyrics.helpBuild") }
        set { UserDefaults.standard.set(newValue, forKey: "lyrics.helpBuild") }
    }
    static var contributorName: String {
        get { UserDefaults.standard.string(forKey: "lyrics.contributorName") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "lyrics.contributorName") }
    }
    static var contributorEmail: String {
        get { UserDefaults.standard.string(forKey: "lyrics.contributorEmail") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "lyrics.contributorEmail") }
    }

    static func hmac(uri: String, timestamp: String) -> String {
        let message = Array((timestamp + uri).utf8)
        let keyBytes = Array(key.utf8)
        var out = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), keyBytes, keyBytes.count, message, message.count, &out)
        return Data(out).base64EncodedString()
    }

    private static func post(_ path: String, hmacUri: String, body: [String: Any]) async throws -> [String: Any] {
        guard let url = URL(string: base + path) else { throw URLError(.badURL) }
        let timestamp = String(Int64(Date().timeIntervalSince1970 * 1000))
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("SimpMusicLyrics/1.0", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(timestamp, forHTTPHeaderField: "X-Timestamp")
        req.setValue(hmac(uri: hmacUri, timestamp: timestamp), forHTTPHeaderField: "X-HMAC")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await Net.session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200 ..< 300).contains(status) else {
            throw NSError(domain: "SimpMusicLyrics", code: status,
                          userInfo: [NSLocalizedDescriptionKey: json["message"] as? String ?? json["error"] as? String ?? "HTTP \(status)"])
        }
        return json
    }

    nonisolated(unsafe) private static var inserting: String?

    /// Sends lyrics found elsewhere (insertSimpMusicLyrics): plain text, the line-synced LRC, and
    /// the rich-sync LRC when the lines carry word timing.
    static func insert(track: Track, duration: Int, lines: [LyricLine]) async throws {
        guard !lines.isEmpty, inserting != track.id else { return }
        inserting = track.id
        defer { inserting = nil }
        let synced = lines.first.map { $0.time >= 0 } ?? false
        let rich = synced && lines.contains { $0.words?.isEmpty == false }
        var body: [String: Any] = [
            "videoId": track.id,
            "songTitle": track.title,
            "artistName": track.artist,
            "albumName": "",
            "durationSeconds": duration,
            "plainLyric": lines.map(\.text).joined(separator: "\n"),
            "trackType": track.isVideo ? "VIDEO" : "SONG",
            "contributor": contributorName,
            "contributorEmail": contributorEmail,
        ]
        if synced { body["syncedLyrics"] = lines.map { "[\(lrcTime($0.time))] \($0.text.isEmpty ? " " : $0.text)" }.joined(separator: "\n") }
        if rich {
            body["richSyncLyrics"] = lines.map { line in
                let words = (line.words ?? []).map { "<\(lrcTime($0.time))>\($0.text)" }.joined(separator: " ")
                return "[\(lrcTime(line.time))] \(words.isEmpty ? line.text : words)"
            }.joined(separator: "\n")
        }
        let json = try await post("", hmacUri: "/v1", body: body)
        AppLog.i("SimpMusicLyrics", "Inserted lyrics \(json["id"] as? String ?? "")")
    }

    static func insertTranslation(videoId: String, lines: [LyricLine], language: String) async throws {
        guard language.count == 2 else { return }
        let lrc = lines.map { "[\(lrcTime($0.time))] \($0.text)" }.joined(separator: "\n")
        _ = try await post("/translated", hmacUri: "/v1/translated", body: [
            "videoId": videoId, "translatedLyric": lrc, "language": language,
            "contributor": contributorName, "contributorEmail": contributorEmail,
        ])
    }

    static func vote(id: String, upvote: Bool) async throws {
        _ = try await post("/vote", hmacUri: "/v1/vote", body: ["id": id, "vote": upvote ? 1 : 0])
    }

    static func voteTranslation(id: String, upvote: Bool) async throws {
        _ = try await post("/translated/vote", hmacUri: "/v1/translated/vote", body: ["id": id, "vote": upvote ? 1 : 0])
    }

    /// mm:ss.cc
    static func lrcTime(_ seconds: Double) -> String {
        let ms = max(0, Int((seconds * 1000).rounded()))
        return String(format: "%02d:%02d.%02d", ms / 60000, (ms % 60000) / 1000, (ms % 1000) / 10)
    }
}
