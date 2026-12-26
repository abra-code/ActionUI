// The paintings: the data, and the one request that gets them. Nothing here knows about ActionUI.
//
// They come from the Art Institute of Chicago's public API (https://api.artic.edu/docs), which needs no key.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking   // URLSession, where it is not part of Foundation
#endif

struct Painting: Sendable, Equatable {
    let id: Int
    let title: String
    let artist: String
    let date: String
    let medium: String
    let story: String
    let imageID: String

    /// 843 and 200 pixels wide are sizes the museum's image server keeps ready.
    var pictureURL: String { "https://www.artic.edu/iiif/2/\(imageID)/full/843,/0/default.jpg" }
    var thumbnailURL: String { "https://www.artic.edu/iiif/2/\(imageID)/full/200,/0/default.jpg" }
    var pageURL: String { "https://www.artic.edu/artworks/\(id)" }
}

enum Gallery {
    /// Paintings the museum marks as both highlights and in the public domain, and that have a short story.
    /// The short story and the facts are CC0; the API's longer "description" is not, so it is not requested.
    static func request() throws -> URLRequest {
        let query: [String: Any] = [
            "limit": 100,
            "fields": ["id", "title", "artist_title", "date_display", "medium_display", "short_description",
                       "image_id", "is_public_domain"],
            "query": ["bool": ["must": [
                ["term": ["is_public_domain": true]],
                ["term": ["is_boosted": true]],
                ["term": ["classification_titles.keyword": "painting"]],
                ["exists": ["field": "short_description"]],
                ["exists": ["field": "image_id"]]
            ]]]
        ]
        var request = URLRequest(url: URL(string: "https://api.artic.edu/api/v1/artworks/search")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: query)
        return request
    }

    static func load() async throws -> [Painting] {
        let (data, response) = try await URLSession.shared.data(for: request())
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try paintings(from: data)
    }

    /// Some stories put titles in HTML emphasis, <em>The Bath</em>; the tags are left out.
    static func plainText(_ story: String) -> String {
        story.replacingOccurrences(of: "</?[A-Za-z]+>", with: "", options: .regularExpression)
    }

    static func paintings(from data: Data) throws -> [Painting] {
        struct Reply: Decodable {
            struct Artwork: Decodable {
                let id: Int
                let title: String?
                let artist_title: String?
                let date_display: String?
                let medium_display: String?
                let short_description: String?
                let image_id: String?
                let is_public_domain: Bool?
            }
            let data: [Artwork]
        }
        return try JSONDecoder().decode(Reply.self, from: data).data.compactMap { artwork in
            guard artwork.is_public_domain == true,
                  let imageID = artwork.image_id, !imageID.isEmpty,
                  let story = artwork.short_description, !story.isEmpty else { return nil }
            return Painting(id: artwork.id, title: artwork.title ?? "Untitled",
                            artist: artwork.artist_title ?? "Unknown artist", date: artwork.date_display ?? "",
                            medium: artwork.medium_display ?? "", story: plainText(story), imageID: imageID)
        }
    }
}
