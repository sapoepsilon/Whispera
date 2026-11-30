// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import Foundation
import Testing
import WhisperaDictation

@testable import Whispera

/// The "Whispera server" row used to call a running speaches server
/// unreachable: it only knew the backend's `GET /transcription/servers`, which
/// an OpenAI-compatible engine answers with 404, and a bare `host:port` never
/// parsed into a URL with a host in the first place.
@MainActor
struct TranscriptionServerProbeTests {
	private final class RequestLog: @unchecked Sendable {
		private let lock = NSLock()
		private var paths: [String] = []
		func record(_ path: String) {
			lock.lock()
			paths.append(path)
			lock.unlock()
		}
		var all: [String] {
			lock.lock()
			defer { lock.unlock() }
			return paths
		}
	}

	nonisolated private static let speachesModels = #"""
		{"data": [
			{"id": "Systran/faster-whisper-small", "task": "automatic-speech-recognition"},
			{"id": "speaches-ai/Kokoro-82M-v1.0-ONNX", "task": "text-to-speech"}
		]}
		"""#

	nonisolated private static let backendServers = #"""
		{"servers": [{
			"id": "speaches-lan", "label": "speaches-lan", "model": "whisper",
			"capabilities": ["realtime"], "status": "online",
			"realtime": {"protocol": "openai-realtime", "path": "/s", "granularity": "utterance"},
			"default": true
		}]}
		"""#

	/// Answers like speaches: `/v1/...` routes exist, everything else is 404.
	private func speachesMock(log: RequestLog) -> MockURLProtocol.Mock {
		MockURLProtocol.make { request in
			let path = request.url?.path ?? ""
			log.record(path)
			let found = path == "/v1/models"
			let response = HTTPURLResponse(
				url: request.url!, statusCode: found ? 200 : 404, httpVersion: nil, headerFields: nil)!
			return (response, Data((found ? Self.speachesModels : #"{"detail":"Not Found"}"#).utf8))
		}
	}

	private func probe(_ mock: MockURLProtocol.Mock, baseURL: URL? = nil) async throws
		-> TranscriptionServerKind
	{
		try await TranscriptionServerProbe.probe(
			baseURL: baseURL ?? mock.baseURL,
			credentials: StaticCredential(.none),
			apiKeyProvider: { nil },
			session: mock.session,
			timeout: 5)
	}

	// MARK: - URL parsing

	@Test func aBareHostAndPortGetsAnHTTPSchemeAndKeepsItsPort() {
		let url = TranscriptionServerProbe.backendBaseURL(from: "192.168.50.140:8000")
		#expect(url?.absoluteString == "http://192.168.50.140:8000")
		#expect(url?.host == "192.168.50.140")
		#expect(url?.port == 8000)
	}

	@Test func aTypedSchemeAndPathAreKept() {
		#expect(
			TranscriptionServerProbe.backendBaseURL(from: " https://stt.example.com/v1 ")?.absoluteString
				== "https://stt.example.com/v1")
		#expect(
			TranscriptionServerProbe.backendBaseURL(from: "http://127.0.0.1:3000")?.absoluteString
				== "http://127.0.0.1:3000")
	}

	@Test func emptyInputIsNoURL() {
		#expect(TranscriptionServerProbe.backendBaseURL(from: "   ") == nil)
	}

	@Test func theBackendRouteResolvesABareHostToAURLWithAHost() {
		let url = WhisperaSettings.transcriptionServerURL(
			engine: .auto, backendURLString: "192.168.50.140:8000", directURLString: "")
		#expect(url?.host == "192.168.50.140")
		#expect(url?.absoluteString == "http://192.168.50.140:8000")
	}

	// MARK: - Probe

	@Test func anOpenAICompatibleServerIsReachableAtItsV1Base() async throws {
		let log = RequestLog()
		let mock = speachesMock(log: log)

		let kind = try await probe(mock)

		#expect(
			kind
				== .openAICompatible(
					baseURL: URL(string: "http://\(mock.host)/v1")!, models: ["Systran/faster-whisper-small"])
		)
		#expect(log.all == ["/transcription/servers", "/v1/models"])
	}

	@Test func aBaseTypedWithV1IsNotGivenASecondOne() async throws {
		let log = RequestLog()
		let mock = speachesMock(log: log)

		let kind = try await probe(mock, baseURL: URL(string: "http://\(mock.host)/v1")!)

		guard case .openAICompatible(let baseURL, _) = kind else {
			Issue.record("expected an OpenAI-compatible server, got \(kind)")
			return
		}
		#expect(baseURL.absoluteString == "http://\(mock.host)/v1")
		#expect(log.all.last == "/v1/models")
	}

	@Test func aWhisperaBackendIsStillListedAndNotProbedAsOpenAI() async throws {
		let log = RequestLog()
		let mock = MockURLProtocol.make { request in
			log.record(request.url?.path ?? "")
			let response = HTTPURLResponse(
				url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
			return (response, Data(Self.backendServers.utf8))
		}

		let kind = try await probe(mock)

		guard case .whisperaBackend(let servers) = kind else {
			Issue.record("expected a Whispera backend, got \(kind)")
			return
		}
		#expect(servers.map(\.id) == ["speaches-lan"])
		#expect(log.all == ["/transcription/servers"])
	}

	@Test func aDeadHostIsUnreachableAndOnlyTriedOnce() async {
		let log = RequestLog()
		let mock = MockURLProtocol.makeResult { request in
			log.record(request.url?.path ?? "")
			return .failure(URLError(.cannotConnectToHost))
		}

		await #expect(throws: (any Error).self) {
			_ = try await probe(mock)
		}
		#expect(log.all == ["/transcription/servers"])
	}

	@Test func aServerThatIsNeitherSaysSoRatherThanUnreachable() async {
		let mock = MockURLProtocol.make(status: 404, json: #"{"detail":"Not Found"}"#)

		await #expect(throws: TranscriptionServerProbeError.notATranscriptionServer(mock.host)) {
			_ = try await probe(mock)
		}
	}

	// MARK: - What auto and Settings do with the result

	@Test func autoStreamsDirectToAnOpenAICompatibleServer() {
		let base = URL(string: "http://192.168.50.140:8000/v1")!
		let outcome = AutoTranscriber.discoveryOutcome(
			for: .openAICompatible(baseURL: base, models: ["a", "b"]), preferredModel: "b")
		#expect(outcome == .openAICompatible(baseURL: base, model: "b"))

		let resolution = AutoEnginePolicy.resolve(
			serverURLConfigured: true, pinnedServerId: "", discovery: outcome)
		#expect(resolution == .direct(baseURL: base, model: "b"))
	}

	@Test func autoFallsBackToTheFirstModelWhenThePreferredOneIsNotOffered() {
		let base = URL(string: "http://h:8000/v1")!
		let outcome = AutoTranscriber.discoveryOutcome(
			for: .openAICompatible(baseURL: base, models: ["a", "b"]), preferredModel: "other")
		#expect(outcome == .openAICompatible(baseURL: base, model: "a"))
	}

	@Test func autoStaysLocalWhenTheServerHasNoSpeechModels() {
		let outcome = AutoTranscriber.discoveryOutcome(
			for: .openAICompatible(baseURL: URL(string: "http://h:8000/v1")!, models: []),
			preferredModel: "")
		#expect(outcome == .unavailable(reason: "the server lists no transcription models"))
	}

	@Test func settingsShowsAnOpenAIServerAsReachableUnderAutomatic() {
		let presentation = ServersSettingsView.presentation(
			of: .openAICompatible(baseURL: URL(string: "http://192.168.50.140:8000/v1")!, models: ["m"]),
			for: .auto)
		#expect(presentation.error == nil)
		#expect(presentation.note?.contains("http://192.168.50.140:8000/v1") == true)
	}

	@Test func settingsWarnsThatWhisperaStreamingCannotUseAnOpenAIServer() {
		let presentation = ServersSettingsView.presentation(
			of: .openAICompatible(baseURL: URL(string: "http://192.168.50.140:8000/v1")!, models: ["m"]),
			for: .whisperaStreaming)
		#expect(presentation.note == nil)
		#expect(presentation.error?.contains("not a Whispera backend") == true)
	}

	@Test func aDeadHostStillReadsAsUnreachable() {
		#expect(
			ServersSettingsView.fetchErrorMessage(for: URLError(.cannotConnectToHost))
				== "Server unreachable — check the URL.")
	}
}
