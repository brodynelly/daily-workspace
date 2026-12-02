import Foundation

/// Fetches one public feed document. The only network boundary of the Feed page.
protocol FeedFetching: Sendable {
    func fetch(_ url: URL) async throws -> Data
}

enum FeedFetchError: Error, Equatable {
    /// Only `https` feeds are read.
    case insecure
    case http(status: Int)
    case tooLarge
}

/// Plain `GET` over an ephemeral session: no cookies, no cache, no credentials and nothing about the person in the
/// request. Responses over 4 MiB are refused while downloading, before the whole body is held in memory.
struct URLSessionFeedFetcher: FeedFetching {
    static let maxBytes = 4 * 1_024 * 1_024

    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    func fetch(_ url: URL) async throws -> Data {
        guard url.scheme?.lowercased() == "https" else { throw FeedFetchError.insecure }
        var request = URLRequest(url: url)
        request.setValue("DailyWorkspace feed reader", forHTTPHeaderField: "User-Agent")
        request.setValue(
            "application/rss+xml, application/atom+xml, application/xml;q=0.9, text/xml;q=0.8",
            forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw FeedFetchError.http(status: 0) }
        guard (200..<300).contains(http.statusCode) else { throw FeedFetchError.http(status: http.statusCode) }
        guard http.expectedContentLength <= Int64(Self.maxBytes) else { throw FeedFetchError.tooLarge }
        var data = Data()
        data.reserveCapacity(Int(max(0, http.expectedContentLength)))
        for try await byte in bytes {
            data.append(byte)
            guard data.count <= Self.maxBytes else { throw FeedFetchError.tooLarge }
        }
        return data
    }
}
