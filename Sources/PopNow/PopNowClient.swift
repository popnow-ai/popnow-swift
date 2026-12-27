import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Injectable async HTTP transport closure for ``PopNowClient``.
public typealias PopNowHTTPTransport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

private final class SessionBox: @unchecked Sendable {
    let session: URLSession
    init(session: URLSession) {
        self.session = session
    }
}

private struct NativeEnvelope<T: Decodable>: Decodable {
    let code: Int?
    let msg: String?
    let data: T?
    let requestId: String?

    enum CodingKeys: String, CodingKey {
        case code
        case msg
        case data
        case requestId = "request_id"
    }
}

private struct ModelsListContainer: Decodable {
    let models: [PopNowModel]?
    let items: [PopNowModel]?
}

private struct DownloadURLData: Decodable {
    let url: String?
    let downloadUrl: String?
}

private struct ErrorBody: Decodable {
    struct OpenAIError: Decodable {
        let message: String?
    }
    let code: Int?
    let msg: String?
    let message: String?
    let requestId: String?
    let error: OpenAIError?

    enum CodingKeys: String, CodingKey {
        case code, msg, message, error
        case requestId = "request_id"
    }
}

/// Zero-dependency Swift async/await client for the PopNow API (`https://api.popnow.ai`).
public struct PopNowClient: Sendable {
    private let apiKey: String
    private let baseURL: String
    private let transport: PopNowHTTPTransport
    private let requestTimeout: TimeInterval

    /// Creates a new ``PopNowClient``.
    ///
    /// - Parameters:
    ///   - apiKey: PopNow API key (`sk-popnow-...`).
    ///   - baseURL: API origin, defaulting to `https://api.popnow.ai`.
    ///   - session: Optional `URLSession` used when `transport` is not provided.
    ///   - timeout: Per-request timeout in seconds (default 60).
    ///   - transport: Optional custom async transport (useful for unit testing).
    public init(
        apiKey: String,
        baseURL: String = "https://api.popnow.ai",
        session: URLSession = .shared,
        timeout: TimeInterval = 60,
        transport: PopNowHTTPTransport? = nil
    ) throws {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw PopNowError.invalidConfiguration("apiKey must not be empty")
        }
        var trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmedBase.hasSuffix("/") {
            trimmedBase.removeLast()
        }
        guard URL(string: trimmedBase) != nil else {
            throw PopNowError.invalidConfiguration("baseURL is not a valid URL")
        }

        self.apiKey = trimmedKey
        self.baseURL = trimmedBase
        self.requestTimeout = timeout

        if let transport {
            self.transport = transport
        } else {
            let box = SessionBox(session: session)
            self.transport = { request in
                try await withCheckedThrowingContinuation { continuation in
                    let task = box.session.dataTask(with: request) { data, response, error in
                        if let error {
                            continuation.resume(throwing: error)
                            return
                        }
                        guard let response else {
                            continuation.resume(
                                throwing: PopNowError.invalidResponse("Missing URLResponse")
                            )
                            return
                        }
                        continuation.resume(returning: (data ?? Data(), response))
                    }
                    task.resume()
                }
            }
        }
    }

    /// Lists available models from `GET /api/v1/models`.
    public func listModels(
        modality: String? = nil,
        provider: String? = nil
    ) async throws -> [PopNowModel] {
        var query: [URLQueryItem] = []
        if let modality, !modality.isEmpty {
            query.append(URLQueryItem(name: "modality", value: modality))
        }
        if let provider, !provider.isEmpty {
            query.append(URLQueryItem(name: "provider", value: provider))
        }
        let raw = try await sendRequest(
            method: "GET",
            path: "/api/v1/models",
            queryItems: query
        )
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(NativeEnvelope<[PopNowModel]>.self, from: raw) {
            try validateEnvelope(code: envelope.code, msg: envelope.msg, requestId: envelope.requestId)
            return envelope.data ?? []
        }
        let wrapped = try decoder.decode(NativeEnvelope<ModelsListContainer>.self, from: raw)
        try validateEnvelope(code: wrapped.code, msg: wrapped.msg, requestId: wrapped.requestId)
        return wrapped.data?.models ?? wrapped.data?.items ?? []
    }

    /// Fetches metadata for a single model from `GET /api/v1/models/{model}`.
    public func getModel(_ model: String) async throws -> PopNowModel {
        let clean = model.hasPrefix("/") ? String(model.dropFirst()) : model
        return try await requestNative(
            method: "GET",
            path: "/api/v1/models/\(clean)"
        )
    }

    /// Requests an exact USD cost quote via `POST /api/v1/jobs/quote`.
    public func quoteJob(
        model: String,
        input: [String: JSONValue],
        maxChargeUsd: String? = nil
    ) async throws -> JobQuote {
        var body: [String: JSONValue] = [
            "model": .string(model),
            "input": .object(input),
        ]
        if let maxChargeUsd {
            body["maxChargeUsd"] = .string(maxChargeUsd)
        }
        return try await requestNative(
            method: "POST",
            path: "/api/v1/jobs/quote",
            body: body
        )
    }

    /// Submits an asynchronous generation task via `POST /api/v1/jobs/createTask`.
    public func createTask(
        model: String,
        input: [String: JSONValue],
        quoteId: String? = nil,
        expectedCostUsd: String? = nil,
        callbackUrl: String? = nil,
        idempotencyKey: String? = nil
    ) async throws -> TaskCreated {
        var body: [String: JSONValue] = [
            "model": .string(model),
            "input": .object(input),
        ]
        if let quoteId { body["quoteId"] = .string(quoteId) }
        if let expectedCostUsd { body["expectedCostUsd"] = .string(expectedCostUsd) }
        if let callbackUrl { body["callBackUrl"] = .string(callbackUrl) }

        var headers: [String: String] = [:]
        if let idempotencyKey, !idempotencyKey.isEmpty {
            headers["Idempotency-Key"] = idempotencyKey
        }
        return try await requestNative(
            method: "POST",
            path: "/api/v1/jobs/createTask",
            body: body,
            extraHeaders: headers
        )
    }

    /// Fetches current task status and output via `GET /api/v1/jobs/recordInfo`.
    public func getTask(_ taskId: String) async throws -> TaskRecord {
        try await requestNative(
            method: "GET",
            path: "/api/v1/jobs/recordInfo",
            queryItems: [URLQueryItem(name: "taskId", value: taskId)]
        )
    }

    /// Polls ``getTask(_:)`` until the task reaches a terminal state.
    public func waitForTask(
        _ taskId: String,
        pollInterval: TimeInterval = 2.0,
        timeout: TimeInterval = 600.0
    ) async throws -> TaskRecord {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let record = try await getTask(taskId)
            if record.state.isTerminal {
                return record
            }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                throw PopNowError.timeout(taskId: taskId, lastState: record.state)
            }
            let delay = min(max(pollInterval, 0.001), remaining)
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
    }

    /// Lists jobs via `GET /api/v1/jobs`.
    public func listJobs(
        limit: Int? = nil,
        cursor: String? = nil,
        state: TaskState? = nil
    ) async throws -> JobListPage {
        var query: [URLQueryItem] = []
        if let limit { query.append(URLQueryItem(name: "limit", value: String(limit))) }
        if let cursor, !cursor.isEmpty { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let state { query.append(URLQueryItem(name: "state", value: state.rawValue)) }
        return try await requestNative(
            method: "GET",
            path: "/api/v1/jobs",
            queryItems: query
        )
    }

    /// Retries a task via `POST /api/v1/jobs/retry`.
    public func retryJob(_ taskId: String) async throws -> TaskCreated {
        try await requestNative(
            method: "POST",
            path: "/api/v1/jobs/retry",
            body: ["taskId": .string(taskId)]
        )
    }

    /// Purges task outputs via `POST /api/v1/jobs/purge`.
    public func purgeJob(_ taskId: String) async throws -> [String: JSONValue] {
        try await requestNative(
            method: "POST",
            path: "/api/v1/jobs/purge",
            body: ["taskId": .string(taskId)]
        )
    }

    /// Fetches USD API usage via `GET /api/v1/usage`.
    public func getUsage(from: String? = nil, to: String? = nil) async throws -> UsageSummary {
        var query: [URLQueryItem] = []
        if let from, !from.isEmpty { query.append(URLQueryItem(name: "from", value: from)) }
        if let to, !to.isEmpty { query.append(URLQueryItem(name: "to", value: to)) }
        return try await requestNative(
            method: "GET",
            path: "/api/v1/usage",
            queryItems: query
        )
    }

    /// Resolves a signed download URL via `POST /api/v1/common/download-url`.
    public func getDownloadUrl(_ assetUrl: String) async throws -> String {
        let data: DownloadURLData = try await requestNative(
            method: "POST",
            path: "/api/v1/common/download-url",
            body: ["url": .string(assetUrl)]
        )
        guard let url = data.url ?? data.downloadUrl else {
            throw PopNowError.invalidResponse("Missing download URL in response")
        }
        return url
    }

    /// Creates an OpenAI-compatible chat completion via `POST /v1/chat/completions`.
    public func chatCompletions(
        model: String,
        messages: [ChatMessage],
        temperature: Double? = nil,
        maxTokens: Int? = nil
    ) async throws -> ChatCompletion {
        var payload: [String: JSONValue] = [
            "model": .string(model),
            "messages": .array(
                messages.map { .object(["role": .string($0.role), "content": .string($0.content)]) }
            ),
        ]
        if let temperature { payload["temperature"] = .double(temperature) }
        if let maxTokens { payload["max_tokens"] = .int(maxTokens) }

        let data = try await sendRequest(
            method: "POST",
            path: "/v1/chat/completions",
            body: payload
        )
        return try JSONDecoder().decode(ChatCompletion.self, from: data)
    }

    private func requestNative<T: Decodable>(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: [String: JSONValue]? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> T {
        let raw = try await sendRequest(
            method: method,
            path: path,
            queryItems: queryItems,
            body: body,
            extraHeaders: extraHeaders
        )
        let envelope = try JSONDecoder().decode(NativeEnvelope<T>.self, from: raw)
        try validateEnvelope(
            code: envelope.code,
            msg: envelope.msg,
            requestId: envelope.requestId
        )
        guard let data = envelope.data else {
            throw PopNowError.invalidResponse("Missing data field in PopNow envelope")
        }
        return data
    }

    private func validateEnvelope(code: Int?, msg: String?, requestId: String?) throws {
        if let code, code != 200 {
            throw PopNowError.apiError(
                message: msg ?? "PopNow API error",
                statusCode: nil,
                code: code,
                requestId: requestId
            )
        }
    }

    private func sendRequest(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: [String: JSONValue]? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> Data {
        guard var components = URLComponents(string: "\(baseURL)\(path)") else {
            throw PopNowError.invalidConfiguration("Could not construct URL for path \(path)")
        }
        if !queryItems.isEmpty {
            components.queryItems = (components.queryItems ?? []) + queryItems
        }
        guard let url = components.url else {
            throw PopNowError.invalidConfiguration("Invalid URL components for path \(path)")
        }

        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.httpMethod = method
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("popnow-swift/0.1.0", forHTTPHeaderField: "User-Agent")
        for (key, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }

        let (data, response) = try await transport(request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw PopNowError.invalidResponse("Non-HTTP response received")
        }

        if httpResponse.statusCode >= 400 {
            if let parsed = try? JSONDecoder().decode(ErrorBody.self, from: data) {
                let message = parsed.error?.message
                    ?? parsed.msg
                    ?? parsed.message
                    ?? "HTTP \(httpResponse.statusCode)"
                throw PopNowError.apiError(
                    message: message,
                    statusCode: httpResponse.statusCode,
                    code: parsed.code,
                    requestId: parsed.requestId
                )
            }
            let text = String(data: data, encoding: .utf8) ?? "HTTP \(httpResponse.statusCode)"
            throw PopNowError.apiError(
                message: text,
                statusCode: httpResponse.statusCode,
                code: nil,
                requestId: nil
            )
        }

        return data
    }
}
