import Foundation
import XCTest
@testable import OrionSleepSyncer

final class OAuthAndPKCETests: XCTestCase {
    func testPKCE_RFC7636KnownVector() {
        // RFC 7636 Appendix B official test vector:
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let expectedChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        XCTAssertEqual(PKCEHelper.codeChallenge(for: verifier), expectedChallenge)
    }

    func testPKCEGeneratePairFormat() {
        let pair = PKCEHelper.generatePair()
        XCTAssertEqual(pair.method, "S256")
        XCTAssertGreaterThanOrEqual(pair.codeVerifier.count, 43)
        XCTAssertFalse(pair.codeVerifier.contains("="))
        XCTAssertFalse(pair.codeChallenge.contains("+"))
        XCTAssertFalse(pair.codeChallenge.contains("/"))
        XCTAssertEqual(PKCEHelper.codeChallenge(for: pair.codeVerifier), pair.codeChallenge)
    }

    func testOrionLiveMetadataDecoding() throws {
        let prmJSON = """
        {"resource":"https://mcp.orionsleep.com","authorization_servers":["https://auth.orionsleep.com"],"scopes_supported":["orion:mcp"],"bearer_methods_supported":["header"],"resource_name":"Orion MCP"}
        """
        let prm = try JSONDecoder().decode(OAuthProtectedResourceMetadata.self, from: Data(prmJSON.utf8))
        XCTAssertEqual(prm.resource, "https://mcp.orionsleep.com")
        XCTAssertEqual(prm.authorizationServers, ["https://auth.orionsleep.com"])
        XCTAssertEqual(prm.scopesSupported, ["orion:mcp"])

        let asJSON = """
        {"issuer":"https://auth.orionsleep.com","authorization_endpoint":"https://app.orionsleep.com/oauth/authorize","token_endpoint":"https://auth.orionsleep.com/oauth/token","protected_resources":["https://api.orionsleep.com","https://mcp.orionsleep.com"],"registration_endpoint":"https://auth.orionsleep.com/oauth/register","scopes_supported":["orion:api","orion:mcp"],"response_types_supported":["code"],"grant_types_supported":["authorization_code","refresh_token"],"token_endpoint_auth_methods_supported":["client_secret_basic","client_secret_post","none"],"code_challenge_methods_supported":["S256"],"authorization_response_iss_parameter_supported":true,"client_id_metadata_document_supported":false}
        """
        let authMeta = try JSONDecoder().decode(OAuthAuthorizationServerMetadata.self, from: Data(asJSON.utf8))
        XCTAssertEqual(authMeta.issuer, "https://auth.orionsleep.com")
        XCTAssertEqual(authMeta.authorizationEndpoint, "https://app.orionsleep.com/oauth/authorize")
        XCTAssertEqual(authMeta.registrationEndpoint, "https://auth.orionsleep.com/oauth/register")
        XCTAssertEqual(authMeta.authorizationResponseIssParameterSupported, true)
        XCTAssertEqual(authMeta.clientIDMetadataDocumentSupported, false)
        XCTAssertTrue(authMeta.tokenEndpointAuthMethodsSupported?.contains("none") == true)
    }

    func testWWWAuthenticateChallengeParsing() {
        let header = #"Bearer realm="OAuth", resource_metadata="https://mcp.orionsleep.com/.well-known/oauth-protected-resource", scope="orion:mcp""#
        let parsed = WWWAuthenticateChallenge.parse(header)
        XCTAssertEqual(parsed?.scheme, "Bearer")
        XCTAssertEqual(parsed?.realm, "OAuth")
        XCTAssertEqual(parsed?.resourceMetadataURL, "https://mcp.orionsleep.com/.well-known/oauth-protected-resource")
        XCTAssertEqual(parsed?.scope, "orion:mcp")
    }

    func testBuildAuthorizationURLIncludesResourceAndPKCE() throws {
        let endpoints = SleepSessionFixtures.makeOAuthEndpoints()
        let pkce = PKCEHelper.generatePair()
        let url = try OrionOAuthService.buildAuthorizationURL(
            authMetadata: endpoints.authorizationServer,
            protectedResource: endpoints.protectedResource,
            clientID: "client-abc",
            redirectURI: "http://127.0.0.1:8765/oauth/callback",
            scope: "orion:mcp",
            pkce: pkce,
            state: "state-123"
        )
        let items = Dictionary(
            (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            },
            uniquingKeysWith: { _, latest in latest }
        )
        XCTAssertEqual(url.host, "app.orionsleep.com")
        XCTAssertEqual(items["client_id"], "client-abc")
        XCTAssertEqual(items["code_challenge"], pkce.codeChallenge)
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertEqual(items["resource"], "https://mcp.orionsleep.com")
        XCTAssertEqual(items["scope"], "orion:mcp")
        XCTAssertEqual(items["state"], "state-123")
        XCTAssertEqual(items["redirect_uri"], "http://127.0.0.1:8765/oauth/callback")
        XCTAssertEqual(OrionConnectionConfig.default.redirectURI, OrionConnectionConfig.loopbackRedirectURITemplate)
    }

    func testCallbackValidationChecksStateAndIssuer() throws {
        let validURL = URL(string: "http://127.0.0.1:8765/oauth/callback?code=auth-code-99&state=xyz&iss=https%3A%2F%2Fauth.orionsleep.com")!
        let result = try OrionOAuthService.validateCallbackURL(
            validURL,
            expectedState: "xyz",
            expectedIssuer: "https://auth.orionsleep.com"
        )
        XCTAssertEqual(result.code, "auth-code-99")
        XCTAssertEqual(result.issuer, "https://auth.orionsleep.com")

        let badStateURL = URL(string: "http://127.0.0.1:8765/oauth/callback?code=auth-code-99&state=wrong")!
        XCTAssertThrowsError(try OrionOAuthService.validateCallbackURL(badStateURL, expectedState: "xyz", expectedIssuer: nil))

        let badIssuerURL = URL(string: "http://127.0.0.1:8765/oauth/callback?code=auth-code-99&state=xyz&iss=https%3A%2F%2Fevil.example")!
        XCTAssertThrowsError(try OrionOAuthService.validateCallbackURL(badIssuerURL, expectedState: "xyz", expectedIssuer: "https://auth.orionsleep.com"))
    }

    func testLoopbackHTTPRequestParsesCallbackQuery() {
        let endpoint = LoopbackOAuthEndpoint(host: "127.0.0.1", port: 8765, path: "/oauth/callback")
        let request = "GET /oauth/callback?code=auth-code-99&state=xyz&iss=https%3A%2F%2Fauth.orionsleep.com HTTP/1.1\r\nHost: 127.0.0.1:8765\r\n\r\n"
        let callbackURL = LoopbackOAuthCallbackServer.callbackURL(fromHTTPRequest: request, endpoint: endpoint)
        XCTAssertEqual(callbackURL?.host, "127.0.0.1")
        XCTAssertEqual(callbackURL?.port, 8765)
        XCTAssertEqual(callbackURL?.path, "/oauth/callback")

        let result = try? OrionOAuthService.validateCallbackURL(
            callbackURL!,
            expectedState: "xyz",
            expectedIssuer: "https://auth.orionsleep.com"
        )
        XCTAssertEqual(result?.code, "auth-code-99")
        XCTAssertNil(LoopbackOAuthCallbackServer.callbackURL(fromHTTPRequest: "GET /favicon.ico HTTP/1.1\r\n\r\n", endpoint: endpoint))
    }

    func testLoopbackListenerReceivesCallback() async throws {
        let server = LoopbackOAuthCallbackServer()
        let endpoint = try server.start()
        defer { server.stop() }

        XCTAssertEqual(endpoint.host, "127.0.0.1")
        XCTAssertTrue(endpoint.redirectURI.hasPrefix("http://127.0.0.1:"))
        XCTAssertTrue(endpoint.redirectURI.hasSuffix("/oauth/callback"))

        async let waited = server.waitForCallback(timeout: 5)
        let callback = URL(string: "\(endpoint.redirectURI)?code=loopback-code&state=abc")!
        let (_, response) = try await URLSession.shared.data(from: callback)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)

        let received = try await waited
        let parsed = try OrionOAuthService.validateCallbackURL(received, expectedState: "abc", expectedIssuer: nil)
        XCTAssertEqual(parsed.code, "loopback-code")
    }

    func testTokenPersistenceInSecureStore() throws {
        let store = InMemorySecureStore()
        let service = OrionOAuthService(secureStore: store)
        let tokens = OAuthTokens(
            accessToken: "test-access-token",
            refreshToken: "test-refresh-token",
            scope: "orion:mcp",
            expiresAt: Date().addingTimeInterval(3600)
        )
        try service.saveTokens(tokens)
        let loaded = service.loadStoredTokens()
        XCTAssertEqual(loaded?.accessToken, "test-access-token")
        XCTAssertEqual(loaded?.refreshToken, "test-refresh-token")
        XCTAssertEqual(loaded?.isExpired, false)

        service.clearStoredCredentials()
        XCTAssertNil(service.loadStoredTokens())
    }
}
