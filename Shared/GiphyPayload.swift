import Foundation

enum GiphyPayload {
    static func decode(_ data: Data, stickers: Bool) throws -> [GiphyItem] {
        struct Response: Decodable {
            struct Item: Decodable {
                struct Image: Decodable { let url: URL? }
                let id: String
                let title: String?
                let username: String?
                let source_tld: String?
                let images: [String: Image]
            }
            let data: [Item]
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        return response.data.compactMap { item in
            guard let preview = ["fixed_width_small", "fixed_height_small", "fixed_width_downsampled", "fixed_height_downsampled", "fixed_width_small_still", "fixed_width_still", "original_still"].compactMap({ item.images[$0]?.url }).first(where: TextTools.isGiphyURL),
                  let original = ["downsized", "original"].compactMap({ item.images[$0]?.url }).first(where: TextTools.isGiphyURL) else { return nil }
            let attribution = item.username.flatMap { $0.isEmpty ? nil : "@" + $0 } ?? item.source_tld ?? ""
            return GiphyItem(id: item.id, title: item.title ?? "GIF", previewURL: preview, originalURL: original, isSticker: stickers, attribution: attribution)
        }
    }
}
