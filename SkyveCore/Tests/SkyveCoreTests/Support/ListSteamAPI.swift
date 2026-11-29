import Foundation
import SkyveCore
import Testing

/// Answers Steam's collection request with one collection, and item details with a title per
/// id, `result` 9 for the removed ones, as Steam does. Never reaches the network.
struct ListSteamAPI: SteamHTTPClient {
    static let collectionID: WorkshopID = 3000000100
    let removed: Set<WorkshopID>

    func post(_ url: URL, form: [URLQueryItem]) async throws -> Data {
        if url.lastPathComponent == "v1", url.deletingLastPathComponent().lastPathComponent == "GetCollectionDetails" {
            #expect(form.first { $0.name == "publishedfileids[0]" }?.value == Self.collectionID.description)
            return Data(#"""
                {"response":{"result":1,"resultcount":1,"collectiondetails":[{"publishedfileid":"3000000100","result":1,"children":[
                {"publishedfileid":"3000000001","sortorder":0,"filetype":0},
                {"publishedfileid":"3000000200","sortorder":1,"filetype":2},
                {"publishedfileid":"841000000","sortorder":2,"filetype":0},
                {"publishedfileid":"3000000008","sortorder":3,"filetype":0},
                {"publishedfileid":"3000000009","sortorder":4,"filetype":0}]}]}}
                """#.utf8)
        }
        let ids = form.filter { $0.name.hasPrefix("publishedfileids") }.compactMap(\.value)
        let items = ids.map { id in
            removed.contains(WorkshopID(UInt64(id)!))
                ? #"{"publishedfileid":"\#(id)","result":9}"#
                : #"{"publishedfileid":"\#(id)","result":1,"title":"Title \#(id)","time_updated":1700000000}"#
        }
        return Data(#"{"response":{"result":1,"resultcount":\#(ids.count),"publishedfiledetails":[\#(items.joined(separator: ","))]}}"#.utf8)
    }

    func get(_ url: URL, query: [URLQueryItem]) async throws -> Data {
        Issue.record("unexpected store request to \(url)")
        throw SteamWebAPIError.badStatus(404)
    }
}
