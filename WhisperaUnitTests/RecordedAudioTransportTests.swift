// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import Foundation
import Testing
import WhisperaDictation
import WhisperaOpenAI

@testable import Whispera

/// A finished recording must not reach a realtime engine as one burst. Sent
/// unpaced through the socket, speaches' server VAD re-closed turns, abandoned
/// items and kept fragments: replaying a 75 s dictation from history gave 227
/// characters where the engine's batch endpoint gave 992. A directly addressed
/// engine now gets the recording on `/audio/transcriptions`, and anything that
/// still streams a finite source is held to a multiple of real time.
@MainActor
struct DirectEngineBatchTranscriptionTests {
	private func directTranscriber(mock: MockURLProtocol.Mock, model: String = "speech-model")
		-> StreamingTranscriber
	{
		StreamingTranscriber(
			baseURLProvider: { mock.baseURL },
			directProvider: { true },
			modelProvider: { model },
			urlSession: mock.session)
	}

	private static let oneSecond = [Float](repeating: 0.1, count: 16_000)

	@Test func aRecordingGoesToTheEnginesBatchEndpointNotTheSocket() async throws {
		let mock = MockURLProtocol.make(status: 200, json: #"{"text": "  the whole recording  "}"#)

		let text = try await directTranscriber(mock: mock).transcribe(
			samples: Self.oneSecond, options: TranscriptionOptions(language: "en"))

		#expect(text == "the whole recording")
		let request = MockURLProtocol.lastRequest(host: mock.host)
		#expect(request?.httpMethod == "POST")
		#expect(request?.url?.path == "/audio/transcriptions")
	}

	@Test func aRecordingFileGoesToTheBatchEndpointToo() async throws {
		let mock = MockURLProtocol.make(status: 200, json: #"{"text": "from a file"}"#)
		let url = FileManager.default.temporaryDirectory
			.appendingPathComponent("batch-\(UUID().uuidString).wav")
		try AudioPayload.wav(samples: Self.oneSecond).data.write(to: url)
		defer { try? FileManager.default.removeItem(at: url) }

		let text = try await directTranscriber(mock: mock).transcribe(
			fileAt: url, options: TranscriptionOptions())

		#expect(text == "from a file")
		#expect(MockURLProtocol.lastRequest(host: mock.host)?.url?.path == "/audio/transcriptions")
	}

	@Test func translationUsesTheTranslationsEndpoint() async throws {
		let mock = MockURLProtocol.make(status: 200, json: #"{"text": "translated"}"#)

		let text = try await directTranscriber(mock: mock).transcribe(
			samples: Self.oneSecond, options: TranscriptionOptions(mode: .translate))

		#expect(text == "translated")
		#expect(MockURLProtocol.lastRequest(host: mock.host)?.url?.path == "/audio/translations")
	}

	/// Same sentinel the socket path returns, so `AudioManager` skips paste and
	/// history exactly as it did.
	@Test func anEmptyBatchResultReadsAsNoSpeech() async throws {
		let mock = MockURLProtocol.make(status: 200, json: #"{"text": "   "}"#)

		let text = try await directTranscriber(mock: mock).transcribe(
			samples: Self.oneSecond, options: TranscriptionOptions())

		#expect(text == "No speech detected")
	}

	/// A failed batch request is a failure to report, not a cue to re-send the
	/// recording through the socket that loses text.
	@Test func aServerErrorIsThrownRatherThanFallingBackToTheSocket() async {
		let mock = MockURLProtocol.make(status: 500, json: #"{"error": "boom"}"#)

		await expectHTTP(500) {
			_ = try await directTranscriber(mock: mock).transcribe(
				samples: Self.oneSecond, options: TranscriptionOptions())
		}
	}

	@Test func onlyMissingEndpointStatusesFallBackToTheSocket() {
		#expect(StreamingTranscriber.batchUnavailableStatuses.contains(404))
		#expect(StreamingTranscriber.batchUnavailableStatuses.contains(405))
		#expect(!StreamingTranscriber.batchUnavailableStatuses.contains(401))
		#expect(!StreamingTranscriber.batchUnavailableStatuses.contains(500))
	}
}

extension DirectEngineBatchTranscriptionTests {
	private func expectHTTP(_ status: Int, _ body: () async throws -> Void) async {
		do {
			try await body()
			Issue.record("expected HTTP \(status)")
		} catch let OpenAIError.http(actual, _) {
			#expect(actual == status)
		} catch {
			Issue.record("unexpected error \(error)")
		}
	}
}

struct FiniteSourcePacingTests {
	@Test func aFiniteSourceIsHeldToTheConfiguredMultipleOfRealTime() {
		#expect(DictationAudioPacing.delay(audioSent: 0, elapsed: 0, maxRate: 4) == 0)
		#expect(DictationAudioPacing.delay(audioSent: 4, elapsed: 1, maxRate: 4) == 0)
		#expect(DictationAudioPacing.delay(audioSent: 2, elapsed: 1, maxRate: 4) == 0)
		// 75 s of recording handed over in the first tenth of a second must wait
		// out the rest of its 18.75 s budget.
		#expect(abs(DictationAudioPacing.delay(audioSent: 75, elapsed: 0.1, maxRate: 4) - 18.65) < 0.001)
		#expect(DictationAudioPacing.delay(audioSent: 75, elapsed: 0, maxRate: 0) == 0)
	}

	@Test func finiteSourcesArePacedByDefault() {
		let configuration = DictationConfiguration.directEngine(
			URL(string: "http://127.0.0.1:8000/v1")!, model: "m")
		#expect(configuration.maxFiniteSourceRate == DictationAudioPacing.catchUpRate)
	}

	/// Driven through the shipping `DictationSession` with a fake socket: two
	/// seconds of pushed audio may not reach the wire faster than four times real
	/// time, where it used to go out as fast as the socket accepted it.
	@Test func theSessionPacesAFiniteSourceOnTheWire() async {
		let transport = RecordingTransport()
		var configuration = DictationConfiguration.directEngine(
			URL(string: "http://127.0.0.1:8000/v1")!, model: "m")
		configuration.trailingSilence = 0.05
		configuration.finalTranscriptTimeout = 0.1
		let source = PushAudioSource()
		let seconds = 2.0
		source.push(Data(count: DictationAudioFormat.engine.byteCount(forSeconds: seconds)))
		source.finish()

		_ = try? await DictationSession.transcribe(
			configuration: configuration, credentials: .none, audio: source,
			transport: DictationTransportFactory { transport })

		let span = transport.audioSpan
		#expect(transport.audioFrames > 10)
		#expect(span >= seconds / DictationAudioPacing.catchUpRate * 0.8)
	}
}

/// Answers the handshake and records when each audio frame was sent.
private final class RecordingTransport: DictationTransport, @unchecked Sendable {
	private let lock = NSLock()
	private var pending: [DictationTransportFrame] = []
	private var closed = false
	private var waiter: CheckedContinuation<DictationTransportFrame?, Never>?
	private var sendTimes: [Date] = []

	var audioFrames: Int { lock.withLock { sendTimes.count } }
	var audioSpan: Double {
		lock.withLock {
			guard let first = sendTimes.first, let last = sendTimes.last else { return 0 }
			return last.timeIntervalSince(first)
		}
	}

	func connect(to request: URLRequest) async throws {
		deliver(.text(#"{"type":"session.created","session":{"id":"s"}}"#))
	}

	func send(_ text: String) async throws {
		guard text.contains("input_audio_buffer.append") else { return }
		lock.withLock { sendTimes.append(Date()) }
	}

	func receive() async throws -> DictationTransportFrame? {
		await withCheckedContinuation { continuation in
			let ready: DictationTransportFrame?? = lock.withLock {
				if !pending.isEmpty { return .some(pending.removeFirst()) }
				if closed { return .some(nil) }
				waiter = continuation
				return nil
			}
			if let ready { continuation.resume(returning: ready) }
		}
	}

	func close() async {
		let waiting = lock.withLock { () -> CheckedContinuation<DictationTransportFrame?, Never>? in
			closed = true
			defer { waiter = nil }
			return waiter
		}
		waiting?.resume(returning: nil)
	}

	private func deliver(_ frame: DictationTransportFrame) {
		let waiting = lock.withLock { () -> CheckedContinuation<DictationTransportFrame?, Never>? in
			guard let waiter else {
				pending.append(frame)
				return nil
			}
			self.waiter = nil
			return waiter
		}
		waiting?.resume(returning: frame)
	}
}
