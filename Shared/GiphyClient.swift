import Foundation

enum GiphyError: LocalizedError {
    case missingKey, invalidResponse, rateLimited, tooLarge, invalidURL, server(Int)
    var errorDescription: String? {
        switch self {
        case .missingKey: return "Tap the keyboard gear and paste your GIPHY API key, or paste the setup copied from Prism."
        case .invalidResponse: return "GIPHY returned a response Prism couldn't read."
        case .rateLimited: return "GIPHY's request limit was reached. Try again later."
        case .tooLarge: return "This image is too large. Please choose another."
        case .invalidURL: return "This image link isn't supported."
        case .server(let code): return [401, 403].contains(code) ? "GIPHY rejected this key. Check that it is an API key, then paste it again using the keyboard gear." : "GIPHY couldn't complete the request (\(code))."
        }
    }
}

struct GiphyClient {
    let apiKey: String
    func search(_ query: String, stickers: Bool, offset: Int = 0) async throws -> [GiphyItem] {
        guard !apiKey.isEmpty else { throw GiphyError.missingKey }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let section = stickers ? "stickers" : "gifs"
        let endpoint = query.isEmpty ? "trending" : "search"
        var components = URLComponents(string: "https://api.giphy.com/v1/\(section)/\(endpoint)")!
        components.queryItems = [URLQueryItem(name: "api_key", value: apiKey), URLQueryItem(name: "limit", value: "18"), URLQueryItem(name: "offset", value: String(offset)), URLQueryItem(name: "rating", value: "pg-13"), URLQueryItem(name: "lang", value: "en")]
        if !query.isEmpty { components.queryItems?.append(URLQueryItem(name: "q", value: query)) }
        let data = try await Self.download(components.url!, maximumBytes: 2_000_000)
        return try decode(data, stickers: stickers)
    }

    func favorites(_ items: [GiphyFavorite], stickers: Bool) async throws -> [GiphyItem] {
        guard !apiKey.isEmpty else { throw GiphyError.missingKey }
        let ids = items.filter { $0.isSticker == stickers }.prefix(200).map(\.id)
        guard !ids.isEmpty else { return [] }
        var result: [GiphyItem] = []
        for start in stride(from: 0, to: ids.count, by: 50) {
            try Task.checkCancellation()
            let batch = ids[start..<min(start + 50, ids.count)]
            var components = URLComponents(string: "https://api.giphy.com/v1/gifs")!
            components.queryItems = [URLQueryItem(name: "api_key", value: apiKey), URLQueryItem(name: "ids", value: batch.joined(separator: ",")), URLQueryItem(name: "rating", value: "pg-13")]
            let data = try await Self.download(components.url!, maximumBytes: 4_000_000)
            result.append(contentsOf: try decode(data, stickers: stickers))
        }
        return result
    }

    private func decode(_ data: Data, stickers: Bool) throws -> [GiphyItem] {
        try GiphyPayload.decode(data, stickers: stickers)
    }

    static func download(_ url: URL, maximumBytes: Int) async throws -> Data {
        guard TextTools.isGiphyURL(url) else { throw GiphyError.invalidURL }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 40
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard let response = response as? HTTPURLResponse, let finalURL = response.url, TextTools.isGiphyURL(finalURL) else { throw GiphyError.invalidResponse }
        if response.statusCode == 429 { throw GiphyError.rateLimited }
        guard (200..<300).contains(response.statusCode) else { throw GiphyError.server(response.statusCode) }
        if response.expectedContentLength > maximumBytes { throw GiphyError.tooLarge }
        var data = Data()
        data.reserveCapacity(min(maximumBytes, 128_000))
        for try await byte in bytes {
            guard data.count < maximumBytes else { throw GiphyError.tooLarge }
            data.append(byte)
            if data.count % 16_384 == 0 { try Task.checkCancellation() }
        }
        return data
    }
}
