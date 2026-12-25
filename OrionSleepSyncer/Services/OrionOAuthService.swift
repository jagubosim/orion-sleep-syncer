import AuthenticationServices
import Foundation
import UIKit

public enum OrionOAuthError: Error, LocalizedError, Sendable {
    case invalidServerURL(String)
    case discoveryFailed(String)
    case registrationFailed(String)
    case authorizationURLBuildFailed
    case callbackValidationFailed(String)
    case callbackListenerFailed(String)
    case authorizationCancelled
    case tokenExchangeFailed(String)
    case missingRefreshToken
    case missingAccessToken
    case refreshRejected(String)
    case missingRegisteredClient

    public var errorDescription: String? {
        switch self {
        case .invalidServerURL(let raw):
            return "Invalid Orion MCP server URL: \(raw)"
        case .discoveryFailed(let detail):
            return "OAuth metadata discovery failed: \(detail)"
        case .registrationFailed(let detail):
            return "Dynamic client registration failed: \(detail)"
        case .authorizationURLBuildFailed:
            return "Could not construct the OAuth authorization URL."
        case .callbackValidationFailed(let detail):
            return "OAuth callback validation failed: \(detail)"
        case .callbackListenerFailed(let detail):
            return "OAuth loopback callback failed: \(detail)"
        case .authorizationCancelled:
            return "Orion Sleep sign-in was cancelled."
        case .tokenExchangeFailed(let detail):
            return "Token exchange failed: \(detail)"
        case .missingRefreshToken:
            return "No refresh token is stored. Please sign in again."
        case .missingAccessToken:
            return "No active Orion Sleep access token."
        case .refreshRejected(let detail):
            return "Orion rejected the stored refresh token: \(detail)"
        case .missingRegisteredClient:
            return "No registered Orion OAuth client is stored for token refresh."
        }
    }
}

public struct DiscoveredOAuthEndpoints: Equatable, Sendable {
    public let protectedResource: OAuthProtectedResourceMetadata
    public let authorizationServer: OAuthAuthorizationServerMetadata
}

public struct OAuthCallbackResult: Equatable, Sendable {
    public let code: String
    public let state: String
    public let issuer: String?
}

public final class OrionOAuthService: @unchecked Sendable {
    private static let tokensKey = "orion_oauth_tokens_v1"
    private static let dcrClientKey = "orion_dcr_client_v1"

    private let session: URLSession
    private let secureStore: SecureKeyValueStore

    public init(
        session: URLSession = .shared,
        secureStore: SecureKeyValueStore = KeychainStore()
    ) {
        self.session = session
        self.secureStore = secureStore
    }

    // MARK: - RFC 9728 + RFC 8414 Metadata Discovery

    public func discoverMetadata(mcpServerURLString: String) async throws -> DiscoveredOAuthEndpoints {
        guard let baseURL = URL(string: mcpServerURLString),
              let scheme = baseURL.scheme,
              let host = baseURL.host else {
            throw OrionOAuthError.invalidServerURL(mcpServerURLString)
        }

        let originString = "\(scheme)://\(host)\(baseURL.port.map { ":\($0)" } ?? "")"
        guard let protectedResourceURL = URL(string: "\(originString)/.well-known/oauth-protected-resource") else {
            throw OrionOAuthError.invalidServerURL(originString)
        }

        let protectedResource: OAuthProtectedResourceMetadata = try await fetchJSON(from: protectedResourceURL)

        let authServerBase = protectedResource.authorizationServers.first ?? originString
        let trimmedAuthBase = authServerBase.hasSuffix("/") ? String(authServerBase.dropLast()) : authServerBase
        guard let authServerMetadataURL = URL(string: "\(trimmedAuthBase)/.well-known/oauth-authorization-server") else {
            throw OrionOAuthError.discoveryFailed("Invalid authorization server URL: \(authServerBase)")
        }

        let authMetadata: OAuthAuthorizationServerMetadata
        do {
            authMetadata = try await fetchJSON(from: authServerMetadataURL)
        } catch {
            // Fallback to MCP origin's RFC 8414 metadata document if AS host differs.
            guard let fallbackURL = URL(string: "\(originString)/.well-known/oauth-authorization-server") else {
                throw OrionOAuthError.discoveryFailed(error.localizedDescription)
            }
            authMetadata = try await fetchJSON(from: fallbackURL)
        }

        return DiscoveredOAuthEndpoints(
            protectedResource: protectedResource,
            authorizationServer: authMetadata
        )
    }

    // MARK: - RFC 7591 Dynamic Client Registration

    public func resolveClientCredentials(
        config: OrionConnectionConfig,
        authMetadata: OAuthAuthorizationServerMetadata,
        redirectURI: String? = nil
    ) async throws -> (clientID: String, clientSecret: String?) {
        let effectiveRedirectURI = redirectURI ?? config.redirectURI
        let manualID = config.manualClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manualID.isEmpty {
            let secret = config.manualClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
            return (manualID, secret.isEmpty ? nil : secret)
        }

        if let cached = loadCachedDCRClient() {
            if redirectURI == nil {
                // Token refresh does not need a live loopback port; reuse the registered client.
                return (cached.clientID, cached.clientSecret)
            }
            if cached.redirectURIs?.contains(effectiveRedirectURI) == true {
                return (cached.clientID, cached.clientSecret)
            }
        }

        if redirectURI == nil {
            // Refresh must reuse the client that owns the refresh token. Registering a new
            // loopback client here would make Orion reject the stored refresh token.
            throw OrionOAuthError.missingRegisteredClient
        }

        guard let registrationEndpointString = authMetadata.registrationEndpoint,
              let registrationURL = URL(string: registrationEndpointString) else {
            throw OrionOAuthError.registrationFailed("Server does not advertise a registration_endpoint; provide a manual Client ID in settings.")
        }

        let payload = DynamicClientRegistrationRequest(
            clientName: "Orion Sleep Syncer (iOS)",
            redirectURIs: [effectiveRedirectURI],
            grantTypes: ["authorization_code", "refresh_token"],
            responseTypes: ["code"],
            tokenEndpointAuthMethod: "none",
            scope: config.scope
        )

        var request = URLRequest(url: registrationURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OrionOAuthError.registrationFailed("Non-HTTP response from registration endpoint.")
        }
        guard (200...299).contains(http.statusCode) else {
            let snippet = String(data: data, encoding: .utf8) ?? ""
            throw OrionOAuthError.registrationFailed("HTTP \(http.statusCode): \(snippet)")
        }

        let registered = try JSONDecoder().decode(DynamicClientRegistrationResponse.self, from: data)
        let encoded = try JSONEncoder().encode(registered)
        try secureStore.saveData(encoded, forKey: Self.dcrClientKey)
        return (registered.clientID, registered.clientSecret)
    }

    // MARK: - Authorization URL & Callback Parsing

    public static func buildAuthorizationURL(
        authMetadata: OAuthAuthorizationServerMetadata,
        protectedResource: OAuthProtectedResourceMetadata,
        clientID: String,
        redirectURI: String,
        scope: String,
        pkce: PKCEPair,
        state: String
    ) throws -> URL {
        guard var components = URLComponents(string: authMetadata.authorizationEndpoint) else {
            throw OrionOAuthError.authorizationURLBuildFailed
        }

        var items = components.queryItems ?? []
        items.append(contentsOf: [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: pkce.codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: pkce.method),
            URLQueryItem(name: "resource", value: protectedResource.resource)
        ])
        components.queryItems = items

        guard let url = components.url else {
            throw OrionOAuthError.authorizationURLBuildFailed
        }
        return url
    }

    public static func validateCallbackURL(
        _ callbackURL: URL,
        expectedState: String,
        expectedIssuer: String?
    ) throws -> OAuthCallbackResult {
        guard let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) else {
            throw OrionOAuthError.callbackValidationFailed("Malformed callback URL.")
        }

        let queryMap = Dictionary(
            (components.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            },
            uniquingKeysWith: { _, latest in latest }
        )

        if let oauthError = queryMap["error"] {
            let description = queryMap["error_description"] ?? oauthError
            throw OrionOAuthError.callbackValidationFailed(description)
        }

        guard let returnedState = queryMap["state"], returnedState == expectedState else {
            throw OrionOAuthError.callbackValidationFailed("State mismatch — possible CSRF or stale sign-in session.")
        }

        if let expectedIssuer, let returnedIssuer = queryMap["iss"], returnedIssuer != expectedIssuer {
            throw OrionOAuthError.callbackValidationFailed("Issuer mismatch: expected \(expectedIssuer), got \(returnedIssuer).")
        }

        guard let code = queryMap["code"], !code.isEmpty else {
            throw OrionOAuthError.callbackValidationFailed("Missing authorization code.")
        }

        return OAuthCallbackResult(code: code, state: returnedState, issuer: queryMap["iss"])
    }

    // MARK: - Interactive Sign-In via ASWebAuthenticationSession

    public func signInInteractively(
        config: OrionConnectionConfig
    ) async throws -> (tokens: OAuthTokens, endpoints: DiscoveredOAuthEndpoints) {
        let manualBearer = config.manualBearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoints = try await discoverMetadata(mcpServerURLString: config.mcpServerURL)

        if !manualBearer.isEmpty {
            let manualTokens = OAuthTokens(
                accessToken: manualBearer,
                tokenType: "Bearer",
                refreshToken: nil,
                scope: config.scope,
                expiresAt: nil
            )
            try saveTokens(manualTokens)
            return (manualTokens, endpoints)
        }

        let loopbackServer = LoopbackOAuthCallbackServer()
        let loopbackEndpoint: LoopbackOAuthEndpoint
        do {
            loopbackEndpoint = try loopbackServer.start()
        } catch {
            throw OrionOAuthError.callbackListenerFailed(error.localizedDescription)
        }
        defer { loopbackServer.stop() }

        let redirectURI = loopbackEndpoint.redirectURI

        let (clientID, clientSecret) = try await resolveClientCredentials(
            config: config,
            authMetadata: endpoints.authorizationServer,
            redirectURI: redirectURI
        )

        let pkce = PKCEHelper.generatePair()
        let state = PKCEHelper.randomState()
        let authURL = try Self.buildAuthorizationURL(
            authMetadata: endpoints.authorizationServer,
            protectedResource: endpoints.protectedResource,
            clientID: clientID,
            redirectURI: redirectURI,
            scope: config.scope,
            pkce: pkce,
            state: state
        )

        let callbackURL = try await presentLoopbackAuthorization(
            url: authURL,
            server: loopbackServer
        )
        let callback = try Self.validateCallbackURL(
            callbackURL,
            expectedState: state,
            expectedIssuer: endpoints.authorizationServer.authorizationResponseIssParameterSupported == true
                ? endpoints.authorizationServer.issuer
                : nil
        )

        let tokens = try await exchangeAuthorizationCode(
            code: callback.code,
            codeVerifier: pkce.codeVerifier,
            clientID: clientID,
            clientSecret: clientSecret,
            redirectURI: redirectURI,
            resource: endpoints.protectedResource.resource,
            tokenEndpoint: endpoints.authorizationServer.tokenEndpoint
        )

        try saveTokens(tokens)
        return (tokens, endpoints)
    }

    // MARK: - Token Exchange & Refresh

    public func exchangeAuthorizationCode(
        code: String,
        codeVerifier: String,
        clientID: String,
        clientSecret: String?,
        redirectURI: String,
        resource: String,
        tokenEndpoint: String
    ) async throws -> OAuthTokens {
        var params: [String: String] = [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "client_id": clientID,
            "code_verifier": codeVerifier,
            "resource": resource
        ]
        if let clientSecret, !clientSecret.isEmpty {
            params["client_secret"] = clientSecret
        }
        return try await postTokenRequest(params: params, tokenEndpoint: tokenEndpoint)
    }

    public func refreshTokens(
        config: OrionConnectionConfig,
        endpoints: DiscoveredOAuthEndpoints
    ) async throws -> OAuthTokens {
        guard let existing = loadStoredTokens(), let refreshToken = existing.refreshToken else {
            throw OrionOAuthError.missingRefreshToken
        }
        let (clientID, clientSecret) = try await resolveClientCredentials(
            config: config,
            authMetadata: endpoints.authorizationServer
        )
        var params: [String: String] = [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": clientID,
            "resource": endpoints.protectedResource.resource
        ]
        if let clientSecret, !clientSecret.isEmpty {
            params["client_secret"] = clientSecret
        }
        let refreshed: OAuthTokens
        do {
            refreshed = try await postTokenRequest(
                params: params,
                tokenEndpoint: endpoints.authorizationServer.tokenEndpoint
            )
        } catch let error as OrionOAuthError {
            if Self.isRefreshRejection(error) {
                clearStoredCredentials()
                throw OrionOAuthError.refreshRejected(error.localizedDescription)
            }
            throw error
        }
        let merged = OAuthTokens(
            accessToken: refreshed.accessToken,
            tokenType: refreshed.tokenType,
            refreshToken: refreshed.refreshToken ?? refreshToken,
            scope: refreshed.scope ?? existing.scope,
            expiresAt: refreshed.expiresAt
        )
        try saveTokens(merged)
        return merged
    }

    public func restoreSession(
        config: OrionConnectionConfig
    ) async throws -> (tokens: OAuthTokens, endpoints: DiscoveredOAuthEndpoints)? {
        let manualBearer = config.manualBearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manualBearer.isEmpty {
            let endpoints = try await discoverMetadata(mcpServerURLString: config.mcpServerURL)
            let tokens = OAuthTokens(accessToken: manualBearer, refreshToken: nil, scope: config.scope)
            return (tokens, endpoints)
        }
        guard loadStoredTokens() != nil else { return nil }

        let endpoints = try await discoverMetadata(mcpServerURLString: config.mcpServerURL)
        _ = try await validAccessToken(config: config, endpoints: endpoints)
        guard let tokens = loadStoredTokens() else {
            throw OrionOAuthError.missingAccessToken
        }
        return (tokens, endpoints)
    }

    public func validAccessToken(
        config: OrionConnectionConfig,
        endpoints: DiscoveredOAuthEndpoints?
    ) async throws -> String {
        let manualBearer = config.manualBearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manualBearer.isEmpty {
            return manualBearer
        }
        guard let stored = loadStoredTokens() else {
            throw OrionOAuthError.missingAccessToken
        }
        if !stored.isExpired {
            return stored.accessToken
        }

        let resolvedEndpoints: DiscoveredOAuthEndpoints
        if let endpoints {
            resolvedEndpoints = endpoints
        } else {
            resolvedEndpoints = try await discoverMetadata(mcpServerURLString: config.mcpServerURL)
        }

        do {
            let refreshed = try await refreshTokens(config: config, endpoints: resolvedEndpoints)
            return refreshed.accessToken
        } catch let error as OrionOAuthError {
            if case .refreshRejected = error {
                clearStoredCredentials()
            }
            if case .missingRefreshToken = error {
                clearStoredCredentials()
            }
            throw error
        }
    }

    public static func isRefreshRejection(_ error: OrionOAuthError) -> Bool {
        switch error {
        case .refreshRejected, .missingRefreshToken:
            return true
        case .tokenExchangeFailed(let detail):
            let lowered = detail.lowercased()
            return lowered.contains("invalid_grant")
                || lowered.contains("invalid_token")
                || lowered.contains("unauthorized")
                || lowered.contains("http 400")
                || lowered.contains("http 401")
        default:
            return false
        }
    }

    public static func requiresInteractiveSignIn(_ error: Error) -> Bool {
        if let oauth = error as? OrionOAuthError {
            if isRefreshRejection(oauth) { return true }
            if case .missingAccessToken = oauth { return true }
            if case .missingRegisteredClient = oauth { return true }
        }
        return false
    }

    // MARK: - Keychain Persistence

    public func saveTokens(_ tokens: OAuthTokens) throws {
        let encoded = try JSONEncoder().encode(tokens)
        try secureStore.saveData(encoded, forKey: Self.tokensKey)
    }

    public func loadStoredTokens() -> OAuthTokens? {
        guard let data = try? secureStore.loadData(forKey: Self.tokensKey) else { return nil }
        return try? JSONDecoder().decode(OAuthTokens.self, from: data)
    }

    public func loadCachedDCRClient() -> DynamicClientRegistrationResponse? {
        guard let data = try? secureStore.loadData(forKey: Self.dcrClientKey) else { return nil }
        return try? JSONDecoder().decode(DynamicClientRegistrationResponse.self, from: data)
    }

    public func clearStoredCredentials() {
        try? secureStore.deleteValue(forKey: Self.tokensKey)
    }

    public func clearCachedDCRClient() {
        try? secureStore.deleteValue(forKey: Self.dcrClientKey)
    }

    // MARK: - Private Helpers

    private func postTokenRequest(params: [String: String], tokenEndpoint: String) async throws -> OAuthTokens {
        guard let url = URL(string: tokenEndpoint) else {
            throw OrionOAuthError.tokenExchangeFailed("Invalid token endpoint URL: \(tokenEndpoint)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Self.formURLEncoded(params).data(using: .utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OrionOAuthError.tokenExchangeFailed("Non-HTTP response from token endpoint.")
        }
        guard (200...299).contains(http.statusCode) else {
            throw OrionOAuthError.tokenExchangeFailed(Self.sanitizedTokenError(statusCode: http.statusCode, data: data))
        }

        let tokenResponse = try JSONDecoder().decode(OAuthTokenResponse.self, from: data)
        return tokenResponse.toTokens()
    }

    private func fetchJSON<T: Decodable>(from url: URL) async throws -> T {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OrionOAuthError.discoveryFailed("Non-HTTP response from \(url.absoluteString)")
        }
        guard (200...299).contains(http.statusCode) else {
            throw OrionOAuthError.discoveryFailed("HTTP \(http.statusCode) from \(url.absoluteString)")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func sanitizedTokenError(statusCode: Int, data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let code = (object["error"] as? String) ?? (object["error_description"] as? String)
            if let code, !code.isEmpty {
                return "HTTP \(statusCode): \(code)"
            }
        }
        return "HTTP \(statusCode)"
    }

    private static func formURLEncoded(_ params: [String: String]) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return params
            .sorted { $0.key < $1.key }
            .map { key, value in
                let encodedKey = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
                let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return "\(encodedKey)=\(encodedValue)"
            }
            .joined(separator: "&")
    }

    @MainActor
    private func presentLoopbackAuthorization(
        url: URL,
        server: LoopbackOAuthCallbackServer
    ) async throws -> URL {
        let holder = WebAuthSessionHolder()
        let browserTask = Task { @MainActor in
            try await holder.start(url: url)
        }
        let cancelWatcher = Task {
            do {
                try await browserTask.value
            } catch {
                server.stop()
            }
        }

        do {
            let callbackURL = try await server.waitForCallback()
            cancelWatcher.cancel()
            holder.cancel()
            browserTask.cancel()
            return callbackURL
        } catch let error as LoopbackOAuthCallbackError {
            holder.cancel()
            browserTask.cancel()
            cancelWatcher.cancel()
            if case .cancelled = error {
                throw OrionOAuthError.authorizationCancelled
            }
            throw OrionOAuthError.callbackListenerFailed(error.localizedDescription)
        } catch {
            holder.cancel()
            browserTask.cancel()
            cancelWatcher.cancel()
            throw error
        }
    }
}

@MainActor
private final class WebAuthSessionHolder {
    private var session: ASWebAuthenticationSession?
    private var provider: WebAuthPresentationAnchorProvider?
    private var continuation: CheckedContinuation<Void, Error>?
    private var finished = false

    func start(url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            let provider = WebAuthPresentationAnchorProvider()
            self.provider = provider
            // Loopback redirects are HTTP, so ASWebAuthenticationSession cannot intercept them
            // via a custom scheme. The local listener completes the flow instead.
            let authSession = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: nil
            ) { [weak self] _, error in
                guard let self else { return }
                if self.finished { return }
                if let error {
                    let nsError = error as NSError
                    if nsError.domain == ASWebAuthenticationSessionErrorDomain,
                       nsError.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        self.finish(.failure(OrionOAuthError.authorizationCancelled))
                    } else {
                        self.finish(.failure(error))
                    }
                    return
                }
                self.finish(.success(()))
            }
            authSession.presentationContextProvider = provider
            authSession.prefersEphemeralWebBrowserSession = false
            self.session = authSession
            if !authSession.start() {
                self.finish(.failure(OrionOAuthError.callbackListenerFailed("Unable to present the Orion Sleep sign-in browser.")))
            }
        }
    }

    func cancel() {
        finished = true
        session?.cancel()
        session = nil
        provider = nil
        if let continuation {
            self.continuation = nil
            continuation.resume(returning: ())
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        guard !finished else { return }
        finished = true
        session = nil
        provider = nil
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }
}

@MainActor
private final class WebAuthPresentationAnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let activeWindow = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
            return activeWindow
        }
        if let anyWindow = scenes.flatMap(\.windows).first {
            return anyWindow
        }
        return ASPresentationAnchor(windowScene: scenes[0])
    }
}
