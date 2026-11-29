import ECGCore
import Foundation

actor DraftUpdates {
    private(set) var count = 0
    private(set) var latest = ""
    func add(_ value: String) {
        if !value.isEmpty { count += 1; latest = value }
    }
}

private final class StubOllama: URLProtocol {
    enum Scenario { case success, unavailable, missing, remote, incomplete, malformed, mistakenPVC, inventedScore, qualified, lostConnection }
    static var scenario: Scenario = .success
    static var paths: [String] = []
    static var chat: [String: Any] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.host == "127.0.0.1", url.port == 11434 else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return
        }
        Self.paths.append(url.path)
        if Self.scenario == .unavailable {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)); return
        }
        var response: [String: Any]
        switch url.path {
        case "/api/tags":
            let tag: [String: Any] = ["name": OllamaReview.model, "size": 100, "digest": "testdigest"]
            response = ["models": Self.scenario == .missing ? [] : [tag]]
        case "/api/show":
            response = ["capabilities": ["completion", "vision"]]
            if Self.scenario == .remote { response["remote_model"] = "cloud-weight" }
        case "/api/chat":
            var data = request.httpBody ?? Data()
            if data.isEmpty, let stream = request.httpBodyStream {
                stream.open(); defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                while true {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count <= 0 { break }
                    data.append(contentsOf: buffer.prefix(count))
                }
            }
            Self.chat = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let summary: String
            switch Self.scenario {
            case .mistakenPVC: summary = "记录中出现一次疑似室性期前收缩。"
            case .inventedScore: summary = "估计心血管健康评分为85分。"
            case .qualified: summary = "本次未达到疑似室性期前收缩的本机筛查条件。LE8 满分为100分，目前缺项。"
            default: summary = "测试"
            }
            let payload = ["summary": summary, "evidence": ["证据"], "suggestions": ["建议"], "limitations": ["局限"]] as [String: Any]
            let content = String(decoding: (try? JSONSerialization.data(withJSONObject: payload)) ?? Data(), as: UTF8.self)
            response = ["model": OllamaReview.model, "done": true, "done_reason": Self.scenario == .incomplete ? "length" : "stop",
                        "message": ["content": Self.scenario == .malformed ? "{}" : content]]
        default: client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return
        }
        let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        if url.path == "/api/chat", Self.scenario == .success || Self.scenario == .lostConnection {
            let fragment: [String: Any] = ["model": OllamaReview.model, "done": false, "message": ["content": #"{"summary":"逐搏"#]]
            var first = (try? JSONSerialization.data(withJSONObject: fragment)) ?? Data()
            first.append(10)
            client?.urlProtocol(self, didLoad: first)
            if Self.scenario == .lostConnection { client?.urlProtocolDidFinishLoading(self); return }
            response["message"] = ["content": #"复核","evidence":["证据"],"suggestions":["建议"],"limitations":["局限"]}"#]
        }
        client?.urlProtocol(self, didLoad: (try? JSONSerialization.data(withJSONObject: response)) ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func verifyAIContract() async throws {
    var profile = PersonalProfile(); profile[.age] = "42"; profile.history = "合成病史"; profile.medications = "合成用药"
    let trace = Tracing(signal: (0..<3072).map { sin(Double($0) / 50) * 0.4 }, sampleRate: 512)
    let session = ReviewSession(beats: BeatCandidates.propose(in: trace))
    let analysis = ReviewAnalysis(tracing: trace, session: session)
    func snapshot(_ p: PersonalProfile, _ q: String, _ key: String = "test") -> ReviewEvidence {
        ReviewEvidence(tracing: trace, session: session, analysis: analysis, profile: p, recordKey: key, question: q)
    }
    let evidence = snapshot(profile, "合成问题")
    let parts = ["当前年龄 42 岁", "合成病史", "合成用药", "合成问题", "逐搏表", "全部可测 RR", "QTc", "AHA 成人", "Apple PDF"]
    try check(parts.allSatisfy(evidence.text.contains), "缺少解读所需上下文。")
    try check(snapshot(profile, "合成问题").fingerprint == evidence.fingerprint, "相同输入的归档指纹不稳定。")
    try check(snapshot(profile, "").fingerprint != evidence.fingerprint && snapshot(profile, "合成问题", "second").fingerprint != evidence.fingerprint, "问题或记录隔离失效。")
    profile[.age] = "43"; try check(snapshot(profile, "合成问题").fingerprint != evidence.fingerprint, "资料修改未使旧解读失效。")
    let client = OllamaReview(protocols: [StubOllama.self])
    for scenario: StubOllama.Scenario in [.unavailable, .missing, .remote] {
        StubOllama.scenario = scenario
        do { _ = try await client.checkModel(); throw VerificationFailure(message: "不可用或非本机模型检查失效。") }
        catch let error as OllamaProblem {
            switch (scenario, error) {
            case (.unavailable, .offline), (.missing, .modelMissing), (.remote, .remoteModel): break
            default: throw error
            }
        }
    }
    try check(!StubOllama.paths.contains("/api/chat"), "模型预检失败时不应发送健康信息。")
    StubOllama.scenario = .success
    let info = try await client.checkModel(); try check(info.vision && info.digest == "testdigest", "模型视觉能力读取错误。")
    guard let png = WaveformImage.png(trace), png.starts(with: [137,80,78,71]) else { throw VerificationFailure(message: "校准图像编码失败。") }
    let updates = DraftUpdates()
    let review = try await client.interpret(evidence, image: png) { await updates.add($0) }
    let partial = await updates.latest
    try check(partial == "概述\n逐搏" && review.summary == "逐搏复核" && StubOllama.chat["stream"] as? Bool == true, "未在结束帧前显示可读增量。")
    let messages = StubOllama.chat["messages"] as? [[String: Any]]
    try check(StubOllama.chat["model"] as? String == OllamaReview.model && messages?.last?["images"] as? [String] == [png.base64EncodedString()], "图像或模型与请求不一致。")
    try check((messages?.last?["content"] as? String)?.contains(evidence.text) == true, "实际请求未携带完整数据。")
    StubOllama.scenario = .qualified
    _ = try await client.interpret(evidence, image: nil)
    for scenario: StubOllama.Scenario in [.incomplete, .malformed, .mistakenPVC, .inventedScore, .lostConnection] {
        StubOllama.scenario = scenario
        do { _ = try await client.interpret(evidence, image: nil); throw VerificationFailure(message: "未完成输出被展示为完整解读。") }
        catch let error as OllamaProblem {
            switch (scenario, error) {
            case (.lostConnection, .truncated), (.incomplete, .truncated), (.malformed, .malformed), (.mistakenPVC, .inconsistent), (.inventedScore, .inconsistent): break
            default: throw error
            }
        }
    }
}
