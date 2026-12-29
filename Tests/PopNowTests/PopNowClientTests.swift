import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import PopNow

private final class AtomicCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

final class PopNowClientTests: XCTestCase {
    private func makeResponse(url: URL, statusCode: Int = 200) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
    }

    func testRejectsEmptyAPIKey() {
        XCTAssertThrowsError(try PopNowClient(apiKey: "   ")) { error in
            XCTAssertEqual(error as? PopNowError, .invalidConfiguration("apiKey must not be empty"))
        }
    }

    func testBaseURLAndKeyValidationDoesNotEchoCredentials() throws {
        let key = "fixture-invalid-key"
        for url in [
            "/relative", "http://example.test", "http://127.example.test",
            "https://user:\(key)@example.test", "https://example.test?q=\(key)",
            "https://example.test/#\(key)",
        ] {
            XCTAssertThrowsError(try PopNowClient(apiKey: key, baseURL: url)) { error in
                XCTAssertFalse(error.localizedDescription.contains(key))
            }
        }
        XCTAssertThrowsError(try PopNowClient(apiKey: "\(key)\r\ninvalid"))
        XCTAssertThrowsError(try PopNowClient(apiKey: key, timeout: .infinity))
        XCTAssertThrowsError(try PopNowClient(apiKey: key, timeout: 0))
        let client = try PopNowClient(apiKey: key, baseURL: "http://[::1]:9000")
        var output = ""
        dump(client, to: &output)
        XCTAssertFalse(output.contains(key))
        XCTAssertFalse(String(reflecting: client).contains(key))
    }

    func testNormalizedProxyPathAndRequestHeaders() async throws {
        let client = try PopNowClient(
            apiKey: "  fixture-header  ", baseURL: " https://example.test/proxy/// ", timeout: 7.5
        ) { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-header")
            XCTAssertEqual(request.timeoutInterval, 7.5)
            XCTAssertEqual(request.url?.path, "/proxy/api/v1/models")
            XCTAssertFalse(request.url!.absoluteString.contains("fixture-header"))
            let parts = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
            XCTAssertEqual(parts?.queryItems, [URLQueryItem(name: "provider", value: "A & B")])
            return (Data(#"{"code":200,"data":[]}"#.utf8), self.makeResponse(url: request.url!))
        }
        let models = try await client.listModels(provider: "A & B")
        XCTAssertTrue(models.isEmpty)
    }

    func testHTTPAndBusinessErrorsRedactMessagesAndTraceIDs() async throws {
        let key = "fixture-echo"
        for status in [401, 200] {
            let client = try PopNowClient(apiKey: key) { request in
                let message = "Bearer \(key) rejected \(key)"
                let payload: [String: Any] = [
                    "msg": message, "error": ["message": message],
                    "code": 401, "request_id": "req-\(key)",
                ]
                return (
                    try JSONSerialization.data(withJSONObject: payload),
                    self.makeResponse(url: request.url!, statusCode: status)
                )
            }
            do {
                _ = try await client.getUsage()
                XCTFail("Expected rejection")
            } catch let error as PopNowError {
                guard case let .apiError(message, http, code, trace) = error else {
                    return XCTFail("Expected API error")
                }
                XCTAssertEqual(code, 401)
                XCTAssertEqual(http, status == 200 ? nil : 401)
                XCTAssertTrue(message.contains("rejected"))
                XCTAssertTrue(trace?.hasPrefix("req-") == true)
                XCTAssertFalse(error.localizedDescription.contains(key))
                XCTAssertFalse(String(reflecting: error).contains(key))
            }
        }
    }

    func testGatewayFailureDoesNotReplayTaskCreation() async throws {
        let attempts = AtomicCounter()
        let client = try PopNowClient(apiKey: "fixture-plain") { request in
            _ = attempts.increment()
            let body = request.value(forHTTPHeaderField: "Authorization")!
            return (Data(body.utf8), self.makeResponse(url: request.url!, statusCode: 503))
        }
        do {
            _ = try await client.createTask(model: "test", input: [:])
            XCTFail("Expected a gateway error")
        } catch let error as PopNowError {
            XCTAssertFalse(error.localizedDescription.contains("fixture-plain"))
            XCTAssertTrue(error.localizedDescription.contains("http=503"))
        }
        XCTAssertEqual(attempts.count, 1)
    }

    func testRedirectIsNeverDecodedAsASuccess() async throws {
        let client = try PopNowClient(apiKey: "fixture-redirect") { request in
            let body = Data(#"{"code":200,"data":[]}"#.utf8)
            return (body, self.makeResponse(url: request.url!, statusCode: 307))
        }
        do {
            _ = try await client.listModels()
            XCTFail("Expected a redirect error")
        } catch let error as PopNowError {
            XCTAssertTrue(error.localizedDescription.contains("http=307"))
        }
    }

    func testTransportTimeoutKeepsItsCodeWithoutSensitiveDetails() async throws {
        let client = try PopNowClient(apiKey: "fixture-timeout") { request in
            let auth = request.value(forHTTPHeaderField: "Authorization")!
            throw URLError(.timedOut, userInfo: [NSLocalizedDescriptionKey: auth])
        }
        do {
            _ = try await client.getUsage()
            XCTFail("Expected a transport timeout")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .timedOut)
            XCTAssertFalse(error.localizedDescription.contains("fixture-timeout"))
        }
    }

    func testExpiredPollingBudgetDoesNotStartARequest() async throws {
        let client = try PopNowClient(apiKey: "fixture-poll") { _ in
            XCTFail("Unexpected poll")
            throw URLError(.cancelled)
        }
        do {
            _ = try await client.waitForTask("task", timeout: 0)
            XCTFail("Expected local deadline")
        } catch let error as PopNowError {
            XCTAssertEqual(error, .timeout(taskId: "task", lastState: .unknown))
        }
    }

    func testListAndGetModels() async throws {
        let client = try PopNowClient(apiKey: "sk-popnow-test") { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-popnow-test")
            let url = request.url!
            if url.path == "/api/v1/models" {
                let json = """
                {
                  "code": 200,
                  "msg": "ok",
                  "request_id": "req-1",
                  "data": [
                    {
                      "id": "alibaba/z-image-turbo/text-to-image",
                      "modality": "text-to-image",
                      "provider": "alibaba"
                    }
                  ]
                }
                """
                return (Data(json.utf8), self.makeResponse(url: url))
            }
            if url.path == "/api/v1/models/alibaba/z-image-turbo/text-to-image" {
                let json = """
                {
                  "code": 200,
                  "msg": "ok",
                  "request_id": "req-2",
                  "data": {
                    "id": "alibaba/z-image-turbo/text-to-image",
                    "name": "Z-Image Turbo",
                    "modality": "text-to-image"
                  }
                }
                """
                return (Data(json.utf8), self.makeResponse(url: url))
            }
            return (Data(), self.makeResponse(url: url, statusCode: 404))
        }

        let models = try await client.listModels(modality: "text-to-image")
        XCTAssertEqual(models.count, 1)
        XCTAssertEqual(models[0].id, "alibaba/z-image-turbo/text-to-image")

        let detail = try await client.getModel("alibaba/z-image-turbo/text-to-image")
        XCTAssertEqual(detail.name, "Z-Image Turbo")
    }

    func testQuoteCreateAndWaitForTask() async throws {
        let counter = AtomicCounter()
        let client = try PopNowClient(apiKey: "sk-popnow-test") { request in
            let url = request.url!
            switch url.path {
            case "/api/v1/jobs/quote":
                let json = """
                {
                  "code": 200,
                  "msg": "ok",
                  "request_id": "req-q",
                  "data": {
                    "quoteId": "q-10",
                    "model": "kling/3.0/text-to-video",
                    "estimatedCostUsd": "0.4200",
                    "maxChargeUsd": "1.00"
                  }
                }
                """
                return (Data(json.utf8), self.makeResponse(url: url))
            case "/api/v1/jobs/createTask":
                XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), "idem-swift-1")
                let json = """
                {
                  "code": 200,
                  "msg": "ok",
                  "request_id": "req-c",
                  "data": {
                    "taskId": "task-42",
                    "state": "pending",
                    "estimatedCostUsd": "0.4200"
                  }
                }
                """
                return (Data(json.utf8), self.makeResponse(url: url))
            case "/api/v1/jobs/recordInfo":
                let attempt = counter.increment()
                let state = attempt < 2 ? "running" : "succeeded"
                let cost = state == "succeeded" ? "\"0.4200\"" : "null"
                let json = """
                {
                  "code": 200,
                  "msg": "ok",
                  "request_id": "req-r-\(attempt)",
                  "data": {
                    "taskId": "task-42",
                    "state": "\(state)",
                    "costUsd": \(cost),
                    "output": {"url": "https://cdn.popnow.ai/out.mp4"}
                  }
                }
                """
                return (Data(json.utf8), self.makeResponse(url: url))
            default:
                return (Data(), self.makeResponse(url: url, statusCode: 404))
            }
        }

        let quote = try await client.quoteJob(
            model: "kling/3.0/text-to-video",
            input: ["prompt": "Ocean waves at sunrise"],
            maxChargeUsd: "1.00"
        )
        XCTAssertEqual(quote.quoteId, "q-10")
        XCTAssertEqual(quote.estimatedCostUsd, "0.4200")

        let created = try await client.createTask(
            model: "kling/3.0/text-to-video",
            input: ["prompt": "Ocean waves at sunrise"],
            quoteId: quote.quoteId,
            expectedCostUsd: quote.estimatedCostUsd,
            idempotencyKey: "idem-swift-1"
        )
        XCTAssertEqual(created.taskId, "task-42")

        let finalRecord = try await client.waitForTask(
            created.taskId,
            pollInterval: 0.01,
            timeout: 2.0
        )
        XCTAssertEqual(finalRecord.state, .succeeded)
        XCTAssertEqual(finalRecord.costUsd, "0.4200")
        XCTAssertEqual(finalRecord.output?["url"]?.stringValue, "https://cdn.popnow.ai/out.mp4")
    }

    func testChatCompletionsAndUsage() async throws {
        let client = try PopNowClient(apiKey: "sk-popnow-test") { request in
            let url = request.url!
            if url.path == "/v1/chat/completions" {
                let json = """
                {
                  "id": "chatcmpl-1",
                  "model": "anthropic/claude-haiku-5.5/chat",
                  "choices": [
                    {
                      "index": 0,
                      "message": {"role": "assistant", "content": "Hello Swift"},
                      "finish_reason": "stop"
                    }
                  ],
                  "usage": {"prompt_tokens": 8, "completion_tokens": 2, "total_tokens": 10}
                }
                """
                return (Data(json.utf8), self.makeResponse(url: url))
            }
            if url.path == "/api/v1/usage" {
                let json = """
                {
                  "code": 200,
                  "msg": "ok",
                  "data": {
                    "totalCostUsd": "1.2500",
                    "balanceUsd": "18.7500",
                    "requestCount": 4
                  }
                }
                """
                return (Data(json.utf8), self.makeResponse(url: url))
            }
            return (Data(), self.makeResponse(url: url, statusCode: 404))
        }

        let chat = try await client.chatCompletions(
            model: "anthropic/claude-haiku-5.5/chat",
            messages: [ChatMessage(role: "user", content: "Hi")]
        )
        XCTAssertEqual(chat.firstContent, "Hello Swift")
        XCTAssertEqual(chat.usage?.totalTokens, 10)

        let usage = try await client.getUsage()
        XCTAssertEqual(usage.balanceUsd, "18.7500")
        XCTAssertEqual(usage.requestCount, 4)
    }

    func testEnvelopeErrorThrowsPopNowError() async throws {
        let client = try PopNowClient(apiKey: "sk-popnow-test") { request in
            let json = """
            {
              "code": 402,
              "msg": "Insufficient USD API balance",
              "request_id": "req-err"
            }
            """
            return (Data(json.utf8), self.makeResponse(url: request.url!))
        }

        do {
            _ = try await client.getUsage()
            XCTFail("Expected PopNowError")
        } catch let error as PopNowError {
            XCTAssertEqual(
                error,
                .apiError(
                    message: "Insufficient USD API balance",
                    statusCode: nil,
                    code: 402,
                    requestId: "req-err"
                )
            )
        }
    }
}
