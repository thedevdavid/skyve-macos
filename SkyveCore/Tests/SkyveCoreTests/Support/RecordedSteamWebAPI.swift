import FixtureSupport
import Foundation
import SkyveCore
import Synchronization

/// Answers every request with the recorded `GetPublishedFileDetails` response from the
/// fixtures, and keeps the requests it was sent. Tests never reach the network.
final class RecordedSteamWebAPI: SteamHTTPClient {
    struct Request: Equatable {
        var url: URL
        var form: [URLQueryItem]
    }

    private let sent = Mutex<[Request]>([])

    var requests: [Request] { sent.withLock { $0 } }

    static var recordedResponse: Data {
        get throws { try Data(contentsOf: FixtureLayout.committedFolder.appending(path: SteamDetailsRecording.path)) }
    }

    func post(_ url: URL, form: [URLQueryItem]) async throws -> Data {
        sent.withLock { $0.append(Request(url: url, form: form)) }
        return try Self.recordedResponse
    }

    /// Records the store request and answers with no apps.
    func get(_ url: URL, query: [URLQueryItem]) async throws -> Data {
        sent.withLock { $0.append(Request(url: url, form: query)) }
        return Data("{}".utf8)
    }
}
