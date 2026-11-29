import Foundation
import SkyveCore
import Testing

/// Answers Steam's item details request with the same `result`, `time_updated` and `file_size`
/// for every id asked, as Steam would shape them (`file_size` a string). Lets a test give a
/// package a size or a removal the recorded response doesn't hold. Never reaches the network.
struct DetailsSteamAPI: SteamHTTPClient {
    var result: Int
    var timeUpdated: Date
    var fileSize: Int64

    func post(_ url: URL, form: [URLQueryItem]) async throws -> Data {
        let ids = form.filter { $0.name.hasPrefix("publishedfileids") }.compactMap(\.value)
        let items = ids.map { id in
            result == 1 || result == 17
                ? #"{"publishedfileid":"\#(id)","result":\#(result),"title":"Title \#(id)","time_updated":\#(Int(timeUpdated.timeIntervalSince1970)),"file_size":"\#(fileSize)"}"#
                : #"{"publishedfileid":"\#(id)","result":\#(result)}"#
        }
        return Data(#"{"response":{"result":1,"resultcount":\#(ids.count),"publishedfiledetails":[\#(items.joined(separator: ","))]}}"#.utf8)
    }

    func get(_ url: URL, query: [URLQueryItem]) async throws -> Data {
        Issue.record("unexpected store request to \(url)")
        throw SteamWebAPIError.badStatus(404)
    }
}
