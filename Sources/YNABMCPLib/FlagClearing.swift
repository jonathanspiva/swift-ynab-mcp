import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// SwiftYNAB encodes "no flag" as `"flag_color":""`, which YNAB rejects with HTTP 400. YNAB
/// wants `null` to clear a flag, and SwiftYNAB can't send one (it omits nil fields). This
/// protocol sits in the URLSession SwiftYNAB uses and rewrites that one field on the way out.
enum FlagClearing {
    /// `"flag_color"`, a colon (SwiftYNAB pretty-prints, so spaces are allowed), then `""`.
    private static let emptyFlag = try! NSRegularExpression(pattern: #""flag_color"(\s*):(\s*)"""#)

    /// Replace every empty flag color in a JSON request body with null.
    static func rewrite(_ body: Data) -> Data {
        guard let text = String(data: body, encoding: .utf8) else { return body }
        let range = NSRange(text.startIndex..., in: text)
        guard emptyFlag.firstMatch(in: text, range: range) != nil else { return body }
        // A memo or payee containing this text is escaped (`\"flag_color\"...`), so only real
        // fields match.
        let result = emptyFlag.stringByReplacingMatches(
            in: text, range: range, withTemplate: #""flag_color"$1:$2null"#
        )
        return Data(result.utf8)
    }

    private static let lastErrorLock = NSLock()
    nonisolated(unsafe) private static var lastError: String?

    /// Keep the body of the most recent failed response. SwiftYNAB drops it when the body is
    /// not YNAB's standard error JSON, which leaves only "HTTP 400" to go on.
    static func recordFailure(status: Int, body: Data, sentFlag: String? = nil) {
        var text = String(data: body.prefix(500), encoding: .utf8) ?? ""
        if let sentFlag { text += " (sent flag_color: \(sentFlag))" }
        lastErrorLock.lock(); defer { lastErrorLock.unlock() }
        lastError = text.isEmpty ? nil : "HTTP \(status): \(text)"
    }

    /// Body of the most recent failed response, if any.
    static func takeLastFailure() -> String? {
        lastErrorLock.lock(); defer { lastErrorLock.unlock() }
        defer { lastError = nil }
        return lastError
    }

    /// A URLSession for SwiftYNAB that clears flags correctly.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.protocolClasses = [FlagNullingProtocol.self]
        return URLSession(configuration: configuration)
    }
}

final class FlagNullingProtocol: URLProtocol, @unchecked Sendable {
    private static let handledKey = "ynab-mcp.flag-nulling"
    /// Plain session that actually sends the (rewritten) request.
    private static let forwarder = URLSession(configuration: .default)
    private var forwarded: URLSessionDataTask?

    override class func canInit(with request: URLRequest) -> Bool {
        guard URLProtocol.property(forKey: handledKey, in: request) == nil,
              let method = request.httpMethod?.uppercased(),
              ["POST", "PUT", "PATCH"].contains(method) else { return false }
        return true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var outgoing = request
        var sentFlag: String?
        let original = Self.readBody(of: request)
        if let body = original {
            let rewritten = FlagClearing.rewrite(body)
            outgoing.httpBodyStream = nil
            outgoing.httpBody = rewritten
            let text = String(data: rewritten, encoding: .utf8) ?? ""
            if let range = text.range(of: #""flag_color"\s*:\s*[^,}\s\]]*"#, options: .regularExpression) {
                sentFlag = String(text[range]).components(separatedBy: ":").dropFirst().joined(separator: ":")
                    .trimmingCharacters(in: .whitespaces)
            }
        } else {
            sentFlag = "(no body read)"
        }
        // Mark it so this protocol doesn't handle the forwarded request again.
        let marked = (outgoing as NSURLRequest).mutableCopy() as! NSMutableURLRequest
        URLProtocol.setProperty(true, forKey: Self.handledKey, in: marked)

        // Freeze it before the completion handler, which runs on another thread.
        let sentFlagForLog = sentFlag
        forwarded = Self.forwarder.dataTask(with: marked as URLRequest) { [weak self] data, response, error in
            guard let self else { return }
            if let error {
                self.client?.urlProtocol(self, didFailWithError: error)
                return
            }
            if let response {
                if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                    FlagClearing.recordFailure(status: http.statusCode, body: data ?? Data(), sentFlag: sentFlagForLog)
                }
                self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            if let data { self.client?.urlProtocol(self, didLoad: data) }
            self.client?.urlProtocolDidFinishLoading(self)
        }
        forwarded?.resume()
    }

    override func stopLoading() {
        forwarded?.cancel()
        forwarded = nil
    }

    private static func readBody(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
