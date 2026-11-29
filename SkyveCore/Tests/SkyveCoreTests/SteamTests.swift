import FixtureSupport
import Foundation
import SkyveCore
import Synchronization
import Testing

@Suite("Steam")
struct SteamTests {
    static let fetchDate = Date(timeIntervalSince1970: 1_795_700_000)

    // MARK: One stored copy

    @Test("the Compatibility report's Steam rules use the item details a Workshop updates check fetched")
    func workshopCheckFeedsCompatibility() async throws {
        let fixtures = try ImportedFixtures()
        try fixtures.install(CompatibilityTests.networksMod)

        _ = try await fixtures.core.refreshWorkshopUpdates(using: RecordedSteamWebAPI(), now: Self.fetchDate)
        let report = await fixtures.core.compatibilityReport(scope: .installed)

        #expect(report.steamDetailsDate == Self.fetchDate)
        let item = try #require(report.items(for: .workshop(CompatibilityTests.networksMod)).first)
        #expect(item.source == .steam)
    }

    // MARK: The wire format

    @Suite("Wire format", .serialized)
    struct WireFormat {
        @Test("posts the item ids as a form, with no key and no user id")
        func postsForm() async throws {
            let client = StubbedSteam.client(answering: 200, body: Data(#"{"response":{}}"#.utf8))
            let form = [
                URLQueryItem(name: "itemcount", value: "2"),
                URLQueryItem(name: "publishedfileids[0]", value: "841000000"),
                URLQueryItem(name: "publishedfileids[1]", value: "2810000000"),
            ]

            let body = try await client.post(URL(string: "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/")!, form: form)

            let requests = StubbedSteam.requests
            #expect(requests.count == 1)
            let request = try #require(requests.first)
            #expect(request.method == "POST")
            #expect(request.url == "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/")
            #expect(request.contentType == "application/x-www-form-urlencoded")
            #expect(request.body == "itemcount=2&publishedfileids%5B0%5D=841000000&publishedfileids%5B1%5D=2810000000")
            #expect(body == Data(#"{"response":{}}"#.utf8))
        }
    }
}

/// A `URLProtocol` that answers every request itself and keeps what it was sent, so the
/// ``URLSessionSteamClient`` tests never reach the network.
final class StubbedSteam: URLProtocol {
    struct Request: Sendable {
        var method: String?
        var url: String?
        var contentType: String?
        var body: String?
    }

    private struct State {
        var status = 200
        var body = Data()
        var requests: [Request] = []
    }

    private static let state = Mutex(State())

    static var requests: [Request] { state.withLock { $0.requests } }

    /// A client whose session answers with `status` and `body`, with no requests kept yet.
    static func client(answering status: Int, body: Data) -> URLSessionSteamClient {
        state.withLock { $0 = State(status: status, body: body) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubbedSteam.self]
        return URLSessionSteamClient(session: URLSession(configuration: configuration))
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        // Inside a URLProtocol the body arrives as a stream, never as `httpBody`.
        let body = request.httpBodyStream.map(Self.read) ?? request.httpBody
        let (status, data) = Self.state.withLock { state in
            state.requests.append(Request(
                method: request.httpMethod,
                url: request.url?.absoluteString,
                contentType: request.value(forHTTPHeaderField: "Content-Type"),
                body: body.map { String(decoding: $0, as: UTF8.self) }
            ))
            return (state.status, state.body)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
