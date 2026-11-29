import Foundation

/// Sends requests to Steam's public, keyless Web API and store API. The app uses
/// ``URLSessionSteamClient``; tests pass a client that answers with recorded responses.
public protocol SteamHTTPClient: Sendable {
    /// Posts `form` to `url` as `application/x-www-form-urlencoded` and returns the body.
    func post(_ url: URL, form: [URLQueryItem]) async throws -> Data
    /// Gets `url` with `query` added and returns the body.
    func get(_ url: URL, query: [URLQueryItem]) async throws -> Data
}

/// The ``SteamHTTPClient`` that talks to Steam.
public struct URLSessionSteamClient: SteamHTTPClient {
    let session: URLSession

    /// A client on `session`; the app keeps the shared session, and tests pass one whose
    /// requests a `URLProtocol` stub answers.
    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func post(_ url: URL, form: [URLQueryItem]) async throws -> Data {
        var components = URLComponents()
        components.queryItems = form
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("skyve-macos", forHTTPHeaderField: "User-Agent")
        request.httpBody = Data((components.percentEncodedQuery ?? "").utf8)
        return try await send(request)
    }

    public func get(_ url: URL, query: [URLQueryItem]) async throws -> Data {
        var request = URLRequest(url: url.appending(queryItems: query))
        request.setValue("skyve-macos", forHTTPHeaderField: "User-Agent")
        return try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw SteamWebAPIError.badStatus((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return data
    }
}

public enum SteamWebAPIError: Error, Equatable {
    case badStatus(Int)
    case unreadableResponse
}

/// One Workshop item as `ISteamRemoteStorage/GetPublishedFileDetails` describes it.
package struct SteamPublishedFile: Codable, Sendable, Equatable {
    package var id: WorkshopID
    /// `false` when Steam has no such item, as for a removed one.
    package var exists: Bool
    /// Whether the item is gone from the Workshop, as Skyve judges it: any `result` but 1
    /// (found) and 17 (banned).
    package var isRemoved: Bool
    package var title: String?
    package var tags: [String]
    /// When the item was last updated on the Workshop.
    package var timeUpdated: Date?
    /// The size of the item's files on the Workshop, in bytes (`file_size`).
    package var fileSize: Int64?
}

/// The Steam Web API calls the core makes. Only the public, keyless endpoints.
package enum SteamWebAPI {
    package static let publishedFileDetails = URL(string: "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/")!

    /// The most items asked for in one request.
    static let chunkSize = 100

    /// The fields kept in a recorded response; everything else, such as descriptions and the
    /// creator's Steam id, is dropped.
    package static let recordedFields: Set<String> = ["publishedfileid", "result", "title", "time_updated", "file_size", "hcontent_file", "tags"] // swiftlint:disable:this unused_declaration - read by the fixture tool, outside the app build

    /// The form that asks about `ids` in one request: the count and the ids, with no key and
    /// no user id.
    package static func publishedFileDetailsForm(_ ids: some Collection<WorkshopID>) -> [URLQueryItem] {
        [URLQueryItem(name: "itemcount", value: String(ids.count))]
            + ids.enumerated().map { URLQueryItem(name: "publishedfileids[\($0.offset)]", value: $0.element.description) }
    }

    /// The details of `ids`, in chunks of ``chunkSize``.
    package static func publishedFiles(_ ids: [WorkshopID], client: some SteamHTTPClient) async throws -> [SteamPublishedFile] {
        var files: [SteamPublishedFile] = []
        for start in stride(from: 0, to: ids.count, by: chunkSize) {
            let chunk = ids[start..<min(start + chunkSize, ids.count)]
            files += try decode(await client.post(publishedFileDetails, form: publishedFileDetailsForm(chunk)))
        }
        return files
    }

    private static func decode(_ data: Data) throws -> [SteamPublishedFile] {
        struct Response: Decodable {
            struct Body: Decodable { var publishedfiledetails: [Item]? }
            struct Item: Decodable {
                struct Tag: Decodable { var tag: String }
                var publishedfileid: String
                var result: Int
                var title: String?
                var tags: [Tag]?
                var timeUpdated: Int?
                var fileSize: FileSize?

                enum CodingKeys: String, CodingKey {
                    case publishedfileid, result, title, tags
                    case timeUpdated = "time_updated"
                    case fileSize = "file_size"
                }
            }
            /// Steam sends `file_size` as a string of digits; a number reads too.
            struct FileSize: Decodable {
                var bytes: Int64?

                init(from decoder: any Decoder) throws {
                    let value = try decoder.singleValueContainer()
                    bytes = (try? value.decode(Int64.self)) ?? (try? value.decode(String.self)).flatMap { Int64($0) }
                }
            }
            var response: Body
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw SteamWebAPIError.unreadableResponse
        }
        return (response.response.publishedfiledetails ?? []).compactMap { item in
            guard let id = WorkshopID(item.publishedfileid) else { return nil }
            return SteamPublishedFile(
                id: id,
                exists: item.result == 1,
                isRemoved: item.result != 1 && item.result != 17,
                title: item.title,
                tags: item.tags?.map(\.tag) ?? [],
                timeUpdated: item.timeUpdated.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                fileSize: item.fileSize?.bytes
            )
        }
    }
}
