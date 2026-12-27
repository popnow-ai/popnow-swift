import Foundation

/// Errors thrown by ``PopNowClient``.
public enum PopNowError: Error, Sendable, Equatable, LocalizedError {
    case invalidConfiguration(String)
    case apiError(message: String, statusCode: Int?, code: Int?, requestId: String?)
    case invalidResponse(String)
    case timeout(taskId: String, lastState: TaskState)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let detail):
            return "Invalid PopNow configuration: \(detail)"
        case .apiError(let message, let statusCode, let code, let requestId):
            var parts = ["PopNow API error: \(message)"]
            if let statusCode { parts.append("http=\(statusCode)") }
            if let code { parts.append("code=\(code)") }
            if let requestId, !requestId.isEmpty { parts.append("requestId=\(requestId)") }
            return parts.joined(separator: ", ")
        case .invalidResponse(let detail):
            return "Invalid PopNow response: \(detail)"
        case .timeout(let taskId, let lastState):
            return "Timed out waiting for task \(taskId) (last state: \(lastState.rawValue))"
        }
    }
}

/// Lifecycle states returned by `/api/v1/jobs/recordInfo`.
public enum TaskState: String, Codable, Sendable, Equatable {
    case pending
    case running
    case succeeded
    case failed
    case expired
    case unknown

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? ""
        self = TaskState(rawValue: raw) ?? .unknown
    }

    /// True once the task has reached a final state and polling can stop.
    public var isTerminal: Bool {
        switch self {
        case .succeeded, .failed, .expired:
            return true
        case .pending, .running, .unknown:
            return false
        }
    }
}

/// Model entry returned by `/api/v1/models`.
public struct PopNowModel: Codable, Sendable, Equatable {
    public let id: String
    public let name: String?
    public let modality: String?
    public let provider: String?
    public let description: String?
    public let pricing: [String: JSONValue]?

    enum CodingKeys: String, CodingKey {
        case id, model, name, modality, provider, description, pricing
    }

    public init(
        id: String,
        name: String? = nil,
        modality: String? = nil,
        provider: String? = nil,
        description: String? = nil,
        pricing: [String: JSONValue]? = nil
    ) {
        self.id = id
        self.name = name
        self.modality = modality
        self.provider = provider
        self.description = description
        self.pricing = pricing
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let idVal = try container.decodeIfPresent(String.self, forKey: .id)
            ?? container.decodeIfPresent(String.self, forKey: .model)
            ?? ""
        self.id = idVal
        self.name = try container.decodeIfPresent(String.self, forKey: .name)
        self.modality = try container.decodeIfPresent(String.self, forKey: .modality)
        self.provider = try container.decodeIfPresent(String.self, forKey: .provider)
        self.description = try container.decodeIfPresent(String.self, forKey: .description)
        self.pricing = try container.decodeIfPresent([String: JSONValue].self, forKey: .pricing)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(modality, forKey: .modality)
        try container.encodeIfPresent(provider, forKey: .provider)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(pricing, forKey: .pricing)
    }
}

/// Exact USD cost quote returned by `POST /api/v1/jobs/quote`.
public struct JobQuote: Codable, Sendable, Equatable {
    public let quoteId: String?
    public let model: String?
    public let estimatedCostUsd: String?
    public let maxChargeUsd: String?
    public let expiresAt: String?

    public init(
        quoteId: String? = nil,
        model: String? = nil,
        estimatedCostUsd: String? = nil,
        maxChargeUsd: String? = nil,
        expiresAt: String? = nil
    ) {
        self.quoteId = quoteId
        self.model = model
        self.estimatedCostUsd = estimatedCostUsd
        self.maxChargeUsd = maxChargeUsd
        self.expiresAt = expiresAt
    }
}

/// Result returned by `POST /api/v1/jobs/createTask` and `POST /api/v1/jobs/retry`.
public struct TaskCreated: Codable, Sendable, Equatable {
    public let taskId: String
    public let state: TaskState?
    public let estimatedCostUsd: String?
    public let maxChargeUsd: String?

    enum CodingKeys: String, CodingKey {
        case taskId, id, state, estimatedCostUsd, maxChargeUsd
    }

    public init(
        taskId: String,
        state: TaskState? = nil,
        estimatedCostUsd: String? = nil,
        maxChargeUsd: String? = nil
    ) {
        self.taskId = taskId
        self.state = state
        self.estimatedCostUsd = estimatedCostUsd
        self.maxChargeUsd = maxChargeUsd
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.taskId = try container.decodeIfPresent(String.self, forKey: .taskId)
            ?? container.decodeIfPresent(String.self, forKey: .id)
            ?? ""
        self.state = try container.decodeIfPresent(TaskState.self, forKey: .state)
        self.estimatedCostUsd = try container.decodeIfPresent(String.self, forKey: .estimatedCostUsd)
        self.maxChargeUsd = try container.decodeIfPresent(String.self, forKey: .maxChargeUsd)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(taskId, forKey: .taskId)
        try container.encodeIfPresent(state, forKey: .state)
        try container.encodeIfPresent(estimatedCostUsd, forKey: .estimatedCostUsd)
        try container.encodeIfPresent(maxChargeUsd, forKey: .maxChargeUsd)
    }
}

/// Task record returned by `GET /api/v1/jobs/recordInfo`.
public struct TaskRecord: Codable, Sendable, Equatable {
    public let taskId: String
    public let state: TaskState
    public let model: String?
    public let costUsd: String?
    public let estimatedCostUsd: String?
    public let maxChargeUsd: String?
    public let output: [String: JSONValue]?
    public let error: String?

    enum CodingKeys: String, CodingKey {
        case taskId, id, state, model, costUsd, estimatedCostUsd, maxChargeUsd, output, error
    }

    public init(
        taskId: String,
        state: TaskState,
        model: String? = nil,
        costUsd: String? = nil,
        estimatedCostUsd: String? = nil,
        maxChargeUsd: String? = nil,
        output: [String: JSONValue]? = nil,
        error: String? = nil
    ) {
        self.taskId = taskId
        self.state = state
        self.model = model
        self.costUsd = costUsd
        self.estimatedCostUsd = estimatedCostUsd
        self.maxChargeUsd = maxChargeUsd
        self.output = output
        self.error = error
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.taskId = try container.decodeIfPresent(String.self, forKey: .taskId)
            ?? container.decodeIfPresent(String.self, forKey: .id)
            ?? ""
        self.state = try container.decodeIfPresent(TaskState.self, forKey: .state) ?? .unknown
        self.model = try container.decodeIfPresent(String.self, forKey: .model)
        self.costUsd = try container.decodeIfPresent(String.self, forKey: .costUsd)
        self.estimatedCostUsd = try container.decodeIfPresent(String.self, forKey: .estimatedCostUsd)
        self.maxChargeUsd = try container.decodeIfPresent(String.self, forKey: .maxChargeUsd)
        self.output = try container.decodeIfPresent([String: JSONValue].self, forKey: .output)
        self.error = try container.decodeIfPresent(String.self, forKey: .error)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(taskId, forKey: .taskId)
        try container.encode(state, forKey: .state)
        try container.encodeIfPresent(model, forKey: .model)
        try container.encodeIfPresent(costUsd, forKey: .costUsd)
        try container.encodeIfPresent(estimatedCostUsd, forKey: .estimatedCostUsd)
        try container.encodeIfPresent(maxChargeUsd, forKey: .maxChargeUsd)
        try container.encodeIfPresent(output, forKey: .output)
        try container.encodeIfPresent(error, forKey: .error)
    }
}

/// Paginated response returned by `GET /api/v1/jobs`.
public struct JobListPage: Codable, Sendable, Equatable {
    public let items: [TaskRecord]
    public let nextCursor: String?

    enum CodingKeys: String, CodingKey {
        case items, jobs, nextCursor
    }

    public init(items: [TaskRecord], nextCursor: String? = nil) {
        self.items = items
        self.nextCursor = nextCursor
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.items = try container.decodeIfPresent([TaskRecord].self, forKey: .items)
            ?? container.decodeIfPresent([TaskRecord].self, forKey: .jobs)
            ?? []
        self.nextCursor = try container.decodeIfPresent(String.self, forKey: .nextCursor)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(items, forKey: .items)
        try container.encodeIfPresent(nextCursor, forKey: .nextCursor)
    }
}

/// USD API usage summary returned by `GET /api/v1/usage`.
public struct UsageSummary: Codable, Sendable, Equatable {
    public let totalCostUsd: String?
    public let balanceUsd: String?
    public let requestCount: Int?

    public init(totalCostUsd: String? = nil, balanceUsd: String? = nil, requestCount: Int? = nil) {
        self.totalCostUsd = totalCostUsd
        self.balanceUsd = balanceUsd
        self.requestCount = requestCount
    }
}

/// Message in an OpenAI-compatible `/v1/chat/completions` exchange.
public struct ChatMessage: Codable, Sendable, Equatable {
    public let role: String
    public let content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

/// Single choice returned by `/v1/chat/completions`.
public struct ChatChoice: Codable, Sendable, Equatable {
    public let index: Int
    public let message: ChatMessage
    public let finishReason: String?

    enum CodingKeys: String, CodingKey {
        case index
        case message
        case finishReason = "finish_reason"
    }
}

/// Token usage returned by `/v1/chat/completions`.
public struct ChatUsage: Codable, Sendable, Equatable {
    public let promptTokens: Int?
    public let completionTokens: Int?
    public let totalTokens: Int?

    enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
    }
}

/// Completion returned by `POST /v1/chat/completions`.
public struct ChatCompletion: Codable, Sendable, Equatable {
    public let id: String
    public let model: String
    public let choices: [ChatChoice]
    public let usage: ChatUsage?

    /// Content of the first assistant choice, if available.
    public var firstContent: String? {
        choices.first?.message.content
    }
}
