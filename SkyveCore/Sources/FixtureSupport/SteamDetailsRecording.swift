import Foundation
import SkyveCore

/// Records one real `GetPublishedFileDetails` response for the fixtures, cut to the fields the
/// core reads. Descriptions, preview links and the creator's Steam id are dropped, so no
/// third-party text and no account id is committed.
public enum SteamDetailsRecording {
    /// The recorded response's path in the fixture layout.
    public static let path = "SteamWebAPI/GetPublishedFileDetails.json"

    /// Asks Steam's public, keyless Web API about `ids` and writes the trimmed response into
    /// `output`.
    public static func record(ids: [WorkshopID], into output: URL) async throws {
        let response = try await URLSessionSteamClient().post(SteamWebAPI.publishedFileDetails, form: SteamWebAPI.publishedFileDetailsForm(ids))
        let data = try trimmed(response)
        let destination = output.appending(path: path)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination)
    }

    /// The response with only ``SteamWebAPI/recordedFields`` kept in each item.
    public static func trimmed(_ data: Data) throws -> Data {
        guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var response = root["response"] as? [String: Any],
              let entries = response["publishedfiledetails"] as? [[String: Any]]
        else { throw SteamWebAPIError.unreadableResponse }
        response["publishedfiledetails"] = entries.map { $0.filter { SteamWebAPI.recordedFields.contains($0.key) } }
        root["response"] = response
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}
