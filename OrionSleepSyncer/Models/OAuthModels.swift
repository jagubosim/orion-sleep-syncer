import Foundation

public struct OAuthProtectedResourceMetadata: Codable, Equatable, Sendable {
    public let resource: String
    public let authorizationServers: [String]
    public let scopesSupported: [String]?
    public let bearerMethodsSupported: [String]?
    public let resourceName: String?

    enum CodingKeys: String, CodingKey {
        case resource
        case authorizationServers = "authorization_servers"
        case scopesSupported = "scopes_supported"
        case bearerMethodsSupported = "bearer_methods_supported"
        case resourceName = "resource_name"
    }
}

public struct OAuthAuthorizationServerMetadata: Codable, Equatable, Sendable {
    public let issuer: String
    public let authorizationEndpoint: String
    public let tokenEndpoint: String
    public let registrationEndpoint: String?
    public let revocationEndpoint: String?
    public let protectedResources: [String]?
    public let scopesSupported: [String]?
    public let responseTypesSupported: [String]?
    public let grantTypesSupported: [String]?
    public let tokenEndpointAuthMethodsSupported: [String]?
    public let codeChallengeMethodsSupported: [String]?
    public let authorizationResponseIssParameterSupported: Bool?
    public let clientIDMetadataDocumentSupported: Bool?

    enum CodingKeys: String, CodingKey {
        case issuer
        case authorizationEndpoint = "authorization_endpoint"
        case tokenEndpoint = "token_endpoint"
        case registrationEndpoint = "registration_endpoint"
        case revocationEndpoint = "revocation_endpoint"
        case protectedResources = "protected_resources"
        case scopesSupported = "scopes_supported"
        case responseTypesSupported = "response_types_supported"
        case grantTypesSupported = "grant_types_supported"
        case tokenEndpointAuthMethodsSupported = "token_endpoint_auth_methods_supported"
        case codeChallengeMethodsSupported = "code_challenge_methods_supported"
        case authorizationResponseIssParameterSupported = "authorization_response_iss_parameter_supported"
        case clientIDMetadataDocumentSupported = "client_id_metadata_document_supported"
    }
}

public struct DynamicClientRegistrationRequest: Codable, Equatable, Sendable {
    public let clientName: String
    public let redirectURIs: [String]
    public let grantTypes: [String]
    public let responseTypes: [String]
    public let tokenEndpointAuthMethod: String
    public let scope: String

    enum CodingKeys: String, CodingKey {
        case clientName = "client_name"
        case redirectURIs = "redirect_uris"
        case grantTypes = "grant_types"
        case responseTypes = "response_types"
        case tokenEndpointAuthMethod = "token_endpoint_auth_method"
        case scope
    }
}

public struct DynamicClientRegistrationResponse: Codable, Equatable, Sendable {
    public let clientID: String
    public let clientSecret: String?
    public let clientIDIssuedAt: Int?
    public let clientSecretExpiresAt: Int?
    public let redirectURIs: [String]?

    enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
        case clientSecret = "client_secret"
        case clientIDIssuedAt = "client_id_issued_at"
        case clientSecretExpiresAt = "client_secret_expires_at"
        case redirectURIs = "redirect_uris"
    }
}

public struct OAuthTokens: Codable, Equatable, Sendable {
    public let accessToken: String
    public let tokenType: String
    public let refreshToken: String?
    public let scope: String?
    public let expiresAt: Date?

    public var isExpired: Bool {
        guard let expiresAt else { return false }
        return Date().addingTimeInterval(60) >= expiresAt
    }

    public init(
        accessToken: String,
        tokenType: String = "Bearer",
        refreshToken: String? = nil,
        scope: String? = nil,
        expiresAt: Date? = nil
    ) {
        self.accessToken = accessToken
        self.tokenType = tokenType
        self.refreshToken = refreshToken
        self.scope = scope
        self.expiresAt = expiresAt
    }
}

public struct OAuthTokenResponse: Codable, Equatable, Sendable {
    public let accessToken: String
    public let tokenType: String?
    public let refreshToken: String?
    public let scope: String?
    public let expiresIn: Int?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case tokenType = "token_type"
        case refreshToken = "refresh_token"
        case scope
        case expiresIn = "expires_in"
    }

    public init(
        accessToken: String,
        tokenType: String? = "Bearer",
        refreshToken: String? = nil,
        scope: String? = nil,
        expiresIn: Int? = nil
    ) {
        self.accessToken = accessToken
        self.tokenType = tokenType
        self.refreshToken = refreshToken
        self.scope = scope
        self.expiresIn = expiresIn
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        tokenType = try container.decodeIfPresent(String.self, forKey: .tokenType)
        refreshToken = try container.decodeIfPresent(String.self, forKey: .refreshToken)
        scope = try container.decodeIfPresent(String.self, forKey: .scope)
        if let intValue = try? container.decodeIfPresent(Int.self, forKey: .expiresIn) {
            expiresIn = intValue
        } else if let doubleValue = try? container.decodeIfPresent(Double.self, forKey: .expiresIn) {
            expiresIn = Int(doubleValue)
        } else if let stringValue = try? container.decodeIfPresent(String.self, forKey: .expiresIn) {
            expiresIn = Int(stringValue)
        } else {
            expiresIn = nil
        }
    }

    public func toTokens(now: Date = Date()) -> OAuthTokens {
        OAuthTokens(
            accessToken: accessToken,
            tokenType: tokenType ?? "Bearer",
            refreshToken: refreshToken,
            scope: scope,
            expiresAt: expiresIn.map { now.addingTimeInterval(TimeInterval($0)) }
        )
    }
}

public struct WWWAuthenticateChallenge: Equatable, Sendable {
    public let scheme: String
    public let realm: String?
    public let resourceMetadataURL: String?
    public let scope: String?

    public static func parse(_ headerValue: String) -> WWWAuthenticateChallenge? {
        let trimmed = headerValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: " ", maxSplits: 1)
        let scheme = String(parts[0])
        guard parts.count > 1 else {
            return WWWAuthenticateChallenge(scheme: scheme, realm: nil, resourceMetadataURL: nil, scope: nil)
        }
        let paramsText = String(parts[1])
        var params: [String: String] = [:]
        let pattern = #"([A-Za-z0-9_\-]+)\s*=\s*(?:"([^"]*)"|([^,\s]+))"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let nsRange = NSRange(paramsText.startIndex..<paramsText.endIndex, in: paramsText)
            for match in regex.matches(in: paramsText, range: nsRange) {
                if let keyRange = Range(match.range(at: 1), in: paramsText) {
                    let key = String(paramsText[keyRange]).lowercased()
                    if let quotedRange = Range(match.range(at: 2), in: paramsText) {
                        params[key] = String(paramsText[quotedRange])
                    } else if let bareRange = Range(match.range(at: 3), in: paramsText) {
                        params[key] = String(paramsText[bareRange])
                    }
                }
            }
        }
        return WWWAuthenticateChallenge(
            scheme: scheme,
            realm: params["realm"],
            resourceMetadataURL: params["resource_metadata"],
            scope: params["scope"]
        )
    }
}

public struct OrionConnectionConfig: Codable, Equatable, Sendable {
    public var mcpServerURL: String
    public var callbackScheme: String
    public var redirectURI: String
    public var scope: String
    public var manualClientID: String
    public var manualClientSecret: String
    public var manualBearerToken: String

    /// RFC 8252 loopback template. The live port is assigned when the local callback listener starts.
    public static let loopbackRedirectURITemplate = "http://127.0.0.1/oauth/callback"

    public static let `default` = OrionConnectionConfig(
        mcpServerURL: "https://mcp.orionsleep.com",
        callbackScheme: "orionsleepsyncer",
        redirectURI: loopbackRedirectURITemplate,
        scope: "orion:mcp",
        manualClientID: "",
        manualClientSecret: "",
        manualBearerToken: ""
    )
}

public enum OAuthConnectionStatus: Equatable, Sendable {
    case disconnected
    case discovering
    case authenticating
    case connected(method: String)
    case error(String)

    public var label: String {
        switch self {
        case .disconnected: return "Not Connected"
        case .discovering: return "Discovering OAuth…"
        case .authenticating: return "Signing In…"
        case .connected(let method): return "Connected (\(method))"
        case .error: return "Connection Error"
        }
    }

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}
