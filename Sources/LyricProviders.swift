import Foundation

private final class LyricRedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// One short-lived session per lookup. All destinations are fixed here, never
/// taken from a search response. No auth, cross-host redirects, or disk cache.
struct LyricProviders {
    let load: (URLRequest) async throws -> Data

    static func fetch(_ song: LyricSong) async -> LyricSourceResult {
        guard !Task.isCancelled else { return .unavailable }
        if song.player == .apple {
            let local = AppleMusicLyrics.fetch(song)
            guard song.appleFallback, case .unavailable = local, !Task.isCancelled else { return local }
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let providers = LyricProviders { request in
            try Task.checkCancellation()
            let (bytes, response) = try await session.bytes(for: request, delegate: LyricRedirectPolicy())
            let limit = 1024 * 1024
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  response.expectedContentLength <= limit else { throw URLError(.badServerResponse) }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit, !Task.isCancelled else { throw URLError(.dataLengthExceedsMaximum) }
                data.append(byte)
            }
            return data
        }
        return await providers.lookup(song)
    }

    func lookup(_ song: LyricSong) async -> LyricSourceResult {
        do {
            try Task.checkCancellation()
            switch song.player {
            case .netEase:
                guard let id = song.identifier(), let request = NetEaseLyrics.request(id) else { return .unmatched }
                return NetEaseLyrics.parse(try await load(request))
            case .qq: return try await qq(song)
            case .kugou: return try await kugou(song)
            case .apple where !song.appleFallback: return .unavailable
            case .apple, .spotify, .browser: return try await lrclib(song)
            }
        } catch is DecodingError { return .unavailable }
        catch { return .offline }
    }

    private func get<T: Decodable>(_ endpoint: String, _ query: [String: String] = [:]) async throws -> T {
        try Task.checkCancellation()
        var components = URLComponents(string: endpoint)!
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 7)
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Nook/\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev") (https://github.com/BbzZo0/Nook)",
                         forHTTPHeaderField: "User-Agent")
        let data = try await load(request)
        try Task.checkCancellation()
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func qq(_ song: LyricSong) async throws -> LyricSourceResult {
        struct Search: Decodable {
            struct Item: Decodable { let id, name, singer: String }
            struct Matches: Decodable { let itemlist: [Item] }
            struct Results: Decodable { let song: Matches }
            let data: Results
        }
        let search: Search = try await get("https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg",
                                           ["key": song.title + " " + song.artist, "format": "json"])
        let ids = Set(search.data.song.itemlist.compactMap { item in
            song.matches(title: item.name, artist: item.singer) ? Int64(item.id) : nil
        })
        guard ids.count == 1, let id = ids.first, id > 0 else { return .unmatched }
        // The suggestions API omits duration. Check the actual track in the
        // same response as the plain LRC before accepting any lines.
        let query = """
        {"info":{"module":"music.pf_song_detail_svr","method":"get_song_detail_yqq","param":{"song_id":\(id)}},\
        "lyric":{"module":"music.musichallSong.PlayLyricInfo","method":"GetPlayLyricInfo",\
        "param":{"songID":\(id),"trans":1,"qrc":0,"roma":0}}}
        """
        struct Reply: Decodable {
            struct Result<T: Decodable>: Decodable { let code: Int; let data: T? }
            struct Singer: Decodable { let name: String }
            struct TrackInfo: Decodable {
                let id: Int64
                let title: String
                let interval: Double
                let singer: [Singer]
            }
            struct Info: Decodable { let track_info: TrackInfo }
            struct Text: Decodable { let songID: Int64; let lyric: String; let trans: String? }
            let info: Result<Info>
            let lyric: Result<Text>
        }
        let result: Reply = try await get("https://u.y.qq.com/cgi-bin/musicu.fcg", ["data": query, "format": "json"])
        guard result.info.code == 0, let info = result.info.data?.track_info, info.id == id,
              song.matches(title: info.title, artist: info.singer.map(\.name).joined(separator: "/"),
                           seconds: info.interval) else { return .unmatched }
        guard result.lyric.code == 0, let text = result.lyric.data, text.songID == id,
              let data = Data(base64Encoded: text.lyric),
              let sheet = LyricSheet(data, translation: text.trans.flatMap { Data(base64Encoded: $0) })
        else { return .unavailable }
        return .ready(sheet)
    }

    private func kugou(_ song: LyricSong) async throws -> LyricSourceResult {
        struct Search: Decodable {
            struct Item: Decodable { let id, accesskey, song, singer: String; let duration: Double }
            let candidates: [Item]
        }
        let result: Search = try await get("https://lyrics.kugou.com/search",
            ["ver": "1", "client": "pc", "man": "yes", "keyword": song.artist + " - " + song.title])
        let matches = result.candidates.filter {
            song.matches(title: $0.song, artist: $0.singer, seconds: $0.duration / 1000)
        }
        let ms = song.duration * 1000
        guard let item = matches.min(by: { abs($0.duration - ms) < abs($1.duration - ms) }),
              let id = Int64(item.id), id > 0, !item.accesskey.isEmpty, item.accesskey.utf8.count <= 256
        else { return .unmatched }
        struct Reply: Decodable { let status: Int; let content: String }
        let reply: Reply = try await get("https://lyrics.kugou.com/download",
            ["ver": "1", "client": "pc", "id": String(id), "accesskey": item.accesskey, "fmt": "lrc", "charset": "utf8"])
        guard reply.status == 200, let data = Data(base64Encoded: reply.content),
              let sheet = LyricSheet(data) else { return .unavailable }
        return .ready(sheet)
    }

    private func lrclib(_ song: LyricSong) async throws -> LyricSourceResult {
        struct Entry: Decodable {
            let id: Int64
            let trackName, artistName: String
            let duration: Double
            let instrumental: Bool?
            let hasSyncedLyrics: Bool?
            let syncedLyrics: String?
        }
        func matches(_ entry: Entry) -> Bool {
            song.matches(title: entry.trackName, artist: entry.artistName, seconds: entry.duration)
        }
        // v2 returns metadata only, so a search does not load multiple songs' lyrics.
        let result: [Entry] = try await get("https://lrclib.net/api/v2/search",
                                             ["track_name": song.title, "artist_name": song.artist])
        let candidates = result.filter(matches)
        guard !candidates.isEmpty else { return .unmatched }
        let synced = candidates.filter { $0.hasSyncedLyrics == true && $0.id > 0 }
        guard let entry = synced.min(by: { abs($0.duration - song.duration) < abs($1.duration - song.duration) })
        else { return candidates.allSatisfy { $0.instrumental == true } ? .instrumental : .unavailable }
        let response: Entry = try await get("https://lrclib.net/api/get/\(entry.id)")
        guard response.id == entry.id, matches(response), let text = response.syncedLyrics,
              let sheet = LyricSheet(Data(text.utf8)) else { return .unavailable }
        return .ready(sheet)
    }
}
