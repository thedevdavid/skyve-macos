import Foundation

extension SteamWebAPI {
    private static let collectionDetails = URL(string: "https://api.steampowered.com/ISteamRemoteStorage/GetCollectionDetails/v1/")!

    /// The items of the Workshop collection `id`, in Steam's order, from the public, keyless
    /// `GetCollectionDetails`. Collections nested in it are left out. Empty when Steam has no
    /// such collection.
    static func collectionChildren(_ id: WorkshopID, client: some SteamHTTPClient) async throws -> [WorkshopID] {
        let form = [
            URLQueryItem(name: "collectioncount", value: "1"),
            URLQueryItem(name: "publishedfileids[0]", value: id.description),
        ]
        let data = try await client.post(collectionDetails, form: form)
        guard let response = try? JSONDecoder().decode(CollectionDetailsResponse.self, from: data) else {
            throw SteamWebAPIError.unreadableResponse
        }
        let collection = response.response.collectiondetails?.first { $0.result == 1 }
        // File type 0 is an item; 2 is a collection.
        return (collection?.children ?? []).filter { $0.filetype == 0 }.compactMap { WorkshopID($0.publishedfileid) }
    }
}

/// `GetCollectionDetails`'s response, cut to what the core reads.
private struct CollectionDetailsResponse: Decodable {
    struct Body: Decodable { var collectiondetails: [Collection]? }
    struct Collection: Decodable {
        var result: Int
        var children: [Child]?
    }
    struct Child: Decodable {
        var publishedfileid: String
        var filetype: Int
    }
    var response: Body
}

extension SteamWebAPI {
    /// A failed request as the player reads it.
    static func message(for error: any Error) -> String {
        switch error {
        case SteamWebAPIError.badStatus(let status): "Steam answered with HTTP status \(status)"
        case SteamWebAPIError.unreadableResponse: "Steam's answer couldn't be read"
        default: error.localizedDescription
        }
    }
}
