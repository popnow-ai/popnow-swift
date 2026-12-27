# PopNow Swift SDK

Official zero-dependency Swift SDK for the [PopNow API](https://popnow.ai) — generate AI video, images, music, speech, and chat on Apple platforms (macOS, iOS, tvOS, watchOS) and Linux using native `Foundation` / `URLSession` and Swift async/await. Direct pay-as-you-go USD API balance billing; failed tasks are refunded automatically.

## Installation (Swift Package Manager)

Add `popnow-swift` to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/popnow-ai/popnow-swift.git", from: "0.1.0"),
]
```

And add `"PopNow"` to your target dependencies:

```swift
.target(
    name: "YourApp",
    dependencies: [
        .product(name: "PopNow", package: "popnow-swift"),
    ]
)
```

## Quick Start

```swift
import PopNow

let client = try PopNowClient(apiKey: "sk-popnow-...")

let quote = try await client.quoteJob(
    model: "alibaba/z-image-turbo/text-to-image",
    input: ["prompt": "A sunlit glass greenhouse in Kyoto, architectural photography"]
)
print("Estimated USD: \(quote.estimatedCostUsd ?? "unknown")")

let created = try await client.createTask(
    model: "alibaba/z-image-turbo/text-to-image",
    input: ["prompt": "A sunlit glass greenhouse in Kyoto, architectural photography"],
    quoteId: quote.quoteId,
    expectedCostUsd: quote.estimatedCostUsd,
    idempotencyKey: "greenhouse-001"
)

let result = try await client.waitForTask(created.taskId)
print("State: \(result.state.rawValue), Cost USD: \(result.costUsd ?? "0")")
```

## Chat Completions

```swift
let completion = try await client.chatCompletions(
    model: "anthropic/claude-haiku-5.5/chat",
    messages: [
        ChatMessage(role: "user", content: "Write a haiku about light.")
    ]
)
print(completion.firstContent ?? "")
```

## Documentation & License

- API Docs: https://popnow.ai/docs
- Support: support@popnow.ai
- License: MIT (`PopNow AI, LLC`)
