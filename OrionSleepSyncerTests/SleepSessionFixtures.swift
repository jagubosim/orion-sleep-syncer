import Foundation
@testable import OrionSleepSyncer

enum SleepSessionFixtures {
    static func makeSessions(calendar: Calendar = .current) -> [SleepSession] {
        (0..<6).map { offset in
            makeSession(dayOffsetFromDec22: -offset, calendar: calendar)
        }
    }

    static func makeSession(dayOffsetFromDec22: Int = 0, calendar: Calendar = .current) -> SleepSession {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 22
        let dec22 = calendar.date(from: components) ?? Date()
        let wakeDay = calendar.date(byAdding: .day, value: dayOffsetFromDec22, to: dec22) ?? dec22
        let startDate = calendar.date(byAdding: .hour, value: -8, to: wakeDay) ?? wakeDay
        let stages: [SleepStage] = [.awake, .core, .deep, .core, .rem, .core, .awake]
        var epochs: [SleepEpoch] = []
        for index in 0..<42 {
            let start = startDate.addingTimeInterval(TimeInterval(index * 30))
            epochs.append(
                SleepEpoch(
                    startDate: start,
                    endDate: start.addingTimeInterval(30),
                    stage: stages[index % stages.count]
                )
            )
        }
        let endDate = startDate.addingTimeInterval(TimeInterval(epochs.count * 30))
        let vitals = SleepVitals(
            averageHeartRateBPM: 54,
            minimumHeartRateBPM: 48,
            averageHRVSDNNms: 66,
            averageRespiratoryRateBrPM: 14,
            temperatureDeviationCelsius: -0.05,
            averageSpO2Percent: 98.4,
            heartRateSamples: (0..<24).map { index in
                VitalSamplePoint(
                    timestamp: startDate.addingTimeInterval(TimeInterval(index * 900)),
                    value: 52 + Double(index % 5)
                )
            },
            hrvSamples: (0..<8).map { index in
                VitalSamplePoint(
                    timestamp: startDate.addingTimeInterval(TimeInterval(index * 1800)),
                    value: 60 + Double(index)
                )
            },
            respiratoryRateSamples: [
                VitalSamplePoint(timestamp: startDate.addingTimeInterval(1800), value: 14.1)
            ],
            temperatureSamples: [
                VitalSamplePoint(timestamp: startDate.addingTimeInterval(3600), value: -0.05)
            ],
            spo2Samples: [
                VitalSamplePoint(timestamp: startDate.addingTimeInterval(1800), value: 98.4)
            ]
        )
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let nightKey = formatter.string(from: wakeDay)
        return SleepSession(
            id: "fixture-night-\(nightKey)",
            nightKey: nightKey,
            startDate: startDate,
            endDate: endDate,
            sleepScore: 80 + abs(dayOffsetFromDec22),
            readinessSummary: "Test fixture night",
            epochs: epochs,
            vitals: vitals,
            source: "test-fixture"
        )
    }

    static func makeOAuthEndpoints() -> DiscoveredOAuthEndpoints {
        DiscoveredOAuthEndpoints(
            protectedResource: OAuthProtectedResourceMetadata(
                resource: "https://mcp.orionsleep.com",
                authorizationServers: ["https://auth.orionsleep.com"],
                scopesSupported: ["orion:mcp"],
                bearerMethodsSupported: ["header"],
                resourceName: "Orion MCP"
            ),
            authorizationServer: OAuthAuthorizationServerMetadata(
                issuer: "https://auth.orionsleep.com",
                authorizationEndpoint: "https://app.orionsleep.com/oauth/authorize",
                tokenEndpoint: "https://auth.orionsleep.com/oauth/token",
                registrationEndpoint: "https://auth.orionsleep.com/oauth/register",
                revocationEndpoint: "https://auth.orionsleep.com/oauth/token",
                protectedResources: ["https://api.orionsleep.com", "https://mcp.orionsleep.com"],
                scopesSupported: ["orion:api", "orion:mcp"],
                responseTypesSupported: ["code"],
                grantTypesSupported: ["authorization_code", "refresh_token"],
                tokenEndpointAuthMethodsSupported: ["client_secret_basic", "client_secret_post", "none"],
                codeChallengeMethodsSupported: ["S256"],
                authorizationResponseIssParameterSupported: true,
                clientIDMetadataDocumentSupported: false
            )
        )
    }
}
