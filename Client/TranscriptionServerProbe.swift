// SPDX-License-Identifier: MIT
// Copyright (c) 2025-2026 Ismatulla Mansurov

import Foundation
import WhisperaDictation
import WhisperaOpenAI

/// What answered at the address in the "Whispera server" field.
///
/// The field used to assume a Whispera backend and nothing else: it asked
/// `GET /transcription/servers` and called any failure "unreachable". A plain
/// OpenAI-compatible engine such as speaches answers that path with 404, so a
/// server that was up and transcribing read as dead — and a bare `host:port`
/// never reached the network at all, because without a scheme it does not parse
/// into a URL with a host.
enum TranscriptionServerKind: Equatable {
	/// A Whispera backend, and the speech servers it offers.
	case whisperaBackend([DictationServer])
	/// An OpenAI-compatible engine, at the normalised `/v1` base the direct
	/// streaming path will use, with the models it can transcribe with.
	case openAICompatible(baseURL: URL, models: [String])
}

enum TranscriptionServerProbeError: LocalizedError, Equatable {
	case invalidURL
	/// Something answered, but neither as a Whispera backend nor as an
	/// OpenAI-compatible speech server.
	case notATranscriptionServer(String)

	var errorDescription: String? {
		switch self {
		case .invalidURL:
			return "Invalid transcription server URL"
		case .notATranscriptionServer(let destination):
			return "\(destination) answered, but not as a Whispera backend or an OpenAI-compatible speech server."
		}
	}
}

enum TranscriptionServerProbe {
	/// The backend base as typed, with `http://` added when no scheme was given.
	///
	/// No `/v1` is appended: the backend proxy is not an OpenAI-compatible base
	/// and its routes live at the root.
	static func backendBaseURL(from raw: String) -> URL? {
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		let withScheme = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
		guard let components = URLComponents(string: withScheme), let host = components.host, !host.isEmpty
		else { return nil }
		return components.url
	}

	/// Backend discovery first, then — only if something answered and it was not
	/// a backend — the OpenAI-compatible `GET /v1/models` the direct engine
	/// relies on. A host that cannot be reached at all fails on the first probe
	/// and is not tried twice, so a dead address costs one timeout, not two.
	static func probe(
		baseURL: URL,
		credentials: DictationCredentialProvider,
		apiKeyProvider: @escaping @Sendable () -> String?,
		session: URLSession,
		timeout: TimeInterval
	) async throws -> TranscriptionServerKind {
		let destination = baseURL.host ?? baseURL.absoluteString
		let discoveryError: Error
		do {
			let servers = try await discoverServers(
				baseURL: baseURL, credentials: credentials, session: session, timeout: timeout)
			return .whisperaBackend(servers)
		} catch {
			if isTransportFailure(error) { throw error }
			discoveryError = error
		}

		guard let openAIBase = ServerURLNormalizer.normalize(baseURL.absoluteString) else {
			throw discoveryError
		}
		let client = OpenAICompatibleClient(
			baseURL: openAIBase,
			apiKeyProvider: apiKeyProvider,
			session: session,
			configuration: OpenAIClientConfiguration(timeout: timeout, retriesOnce: false),
			logger: .whispera)
		do {
			let models = try await client.transcriptionModels()
			return .openAICompatible(baseURL: openAIBase, models: models.map(\.id))
		} catch {
			AppLogger.shared.general.debug(
				"\(destination) is neither a Whispera backend (\(discoveryError.localizedDescription)) nor an OpenAI-compatible speech server (\(error.localizedDescription))"
			)
			if case OpenAIError.unreachable = error { throw error }
			throw TranscriptionServerProbeError.notATranscriptionServer(destination)
		}
	}

	/// The connection itself failed — nothing answered — as opposed to a server
	/// that answered with something other than a backend's server list.
	static func isTransportFailure(_ error: Error) -> Bool {
		if case StreamingTranscriberError.engineUnreachable = error { return true }
		guard let urlError = error as? URLError else { return false }
		switch urlError.code {
		case .cannotConnectToHost, .cannotFindHost, .timedOut, .notConnectedToInternet,
			.networkConnectionLost, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed:
			return true
		default:
			return false
		}
	}

	/// The speech server's key, but only when the speech server is this same
	/// address: a key saved for one host is never sent to another.
	static func speechKeyProvider(for openAIBase: URL?) -> @Sendable () -> String? {
		let speech = WhisperaSettings.speechServer
		guard let openAIBase, let speechURL = speech.url, speechURL == openAIBase else { return { nil } }
		return speech.keyProvider
	}

	/// The model to stream with: the speech server's own choice when this server
	/// offers it, otherwise the first one it lists.
	static func preferredModel(from models: [String], preferred: String) -> String? {
		if !preferred.isEmpty, models.contains(preferred) { return preferred }
		return models.first
	}
}
