import Foundation

public enum DemoDataProvider {
    public struct DemoPayload: Sendable {
        public let sessions: [SleepSession]
        public let rawInsightsJSON: String
        public let discoveredEndpoints: DiscoveredOAuthEndpoints
    }

    /// Generates 6 realistic Orion Sleep nights centered on Tuesday, Dec 22, 2026,
    /// each with authentic 30-second sleep stage epochs and overnight vitals.
    public static func makeDemoPayload(calendar: Calendar = .current) -> DemoPayload {
        struct NightSpec {
            let wakeDayOffsetFromDec22: Int // 0 = Dec 22, -1 = Dec 21, etc.
            let bedtimeHour: Int
            let bedtimeMinute: Int
            let durationMinutes: Int
            let sleepScore: Int
            let avgHR: Double
            let minHR: Double
            let avgHRV: Double
            let respRate: Double
            let tempDeviation: Double
            let spo2: Double
            let summary: String
            let seed: UInt64
        }

        let specs: [NightSpec] = [
            NightSpec(
                wakeDayOffsetFromDec22: 0,
                bedtimeHour: 22, bedtimeMinute: 46,
                durationMinutes: 472, // 7h 52m in bed
                sleepScore: 89,
                avgHR: 53.4, minHR: 48.0, avgHRV: 68.5, respRate: 13.8, tempDeviation: -0.06, spo2: 98.4,
                summary: "Deep restorative architecture with 1h 44m slow-wave sleep and steady vagal HRV recovery.",
                seed: 20261222
            ),
            NightSpec(
                wakeDayOffsetFromDec22: -1,
                bedtimeHour: 22, bedtimeMinute: 58,
                durationMinutes: 458,
                sleepScore: 85,
                avgHR: 54.8, minHR: 49.0, avgHRV: 63.2, respRate: 14.1, tempDeviation: 0.04, spo2: 98.1,
                summary: "Consistent sleep onset and strong late-night REM cycles with minimal wake fragmentation.",
                seed: 20261221
            ),
            NightSpec(
                wakeDayOffsetFromDec22: -2,
                bedtimeHour: 23, bedtimeMinute: 24,
                durationMinutes: 434,
                sleepScore: 79,
                avgHR: 56.9, minHR: 51.0, avgHRV: 56.4, respRate: 14.5, tempDeviation: 0.14, spo2: 97.6,
                summary: "Slightly later bedtime reduced first-cycle deep sleep; respiratory rate remained stable.",
                seed: 20261220
            ),
            NightSpec(
                wakeDayOffsetFromDec22: -3,
                bedtimeHour: 22, bedtimeMinute: 40,
                durationMinutes: 484,
                sleepScore: 91,
                avgHR: 52.1, minHR: 47.0, avgHRV: 72.8, respRate: 13.5, tempDeviation: -0.11, spo2: 98.7,
                summary: "Peak overnight recovery — lowest resting heart rate and balanced 90-minute ultradian cycles.",
                seed: 20261219
            ),
            NightSpec(
                wakeDayOffsetFromDec22: -4,
                bedtimeHour: 23, bedtimeMinute: 05,
                durationMinutes: 446,
                sleepScore: 83,
                avgHR: 55.2, minHR: 49.5, avgHRV: 61.0, respRate: 14.0, tempDeviation: 0.02, spo2: 98.0,
                summary: "Solid core and REM balance with brief mid-night micro-arousals.",
                seed: 20261218
            ),
            NightSpec(
                wakeDayOffsetFromDec22: -5,
                bedtimeHour: 23, bedtimeMinute: 12,
                durationMinutes: 442,
                sleepScore: 81,
                avgHR: 56.0, minHR: 50.0, avgHRV: 58.7, respRate: 14.3, tempDeviation: 0.08, spo2: 97.8,
                summary: "Baseline Orion Sleep night calibrated across mattress thermal & ballistocardiography sensors.",
                seed: 20261217
            )
        ]

        let dec22 = ReturnWindowConfiguration.defaultStartDate
        let sessions = specs.map { spec -> SleepSession in
            let wakeDay = calendar.date(byAdding: .day, value: spec.wakeDayOffsetFromDec22, to: dec22) ?? dec22
            let bedDay = calendar.date(byAdding: .day, value: -1, to: wakeDay) ?? wakeDay
            var comps = calendar.dateComponents([.year, .month, .day], from: bedDay)
            comps.hour = spec.bedtimeHour
            comps.minute = spec.bedtimeMinute
            comps.second = 0
            let startDate = calendar.date(from: comps) ?? bedDay
            let epochCount = (spec.durationMinutes * 60) / 30
            let endDate = startDate.addingTimeInterval(TimeInterval(epochCount * 30))

            let nightKey = nightKeyFormatter.string(from: wakeDay)
            let epochs = generateRealisticEpochs(startDate: startDate, count: epochCount, seed: spec.seed)
            let vitals = generateRealisticVitals(
                startDate: startDate,
                endDate: endDate,
                avgHR: spec.avgHR,
                minHR: spec.minHR,
                avgHRV: spec.avgHRV,
                respRate: spec.respRate,
                tempDeviation: spec.tempDeviation,
                spo2: spec.spo2,
                seed: spec.seed
            )

            return SleepSession(
                id: "orion-night-\(nightKey)",
                nightKey: nightKey,
                startDate: startDate,
                endDate: endDate,
                sleepScore: spec.sleepScore,
                readinessSummary: spec.summary,
                epochs: epochs,
                vitals: vitals,
                source: "orion-mcp-demo"
            )
        }

        let rawJSON = serializeInsightsJSON(sessions: sessions)
        let endpoints = DiscoveredOAuthEndpoints(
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

        return DemoPayload(sessions: sessions, rawInsightsJSON: rawJSON, discoveredEndpoints: endpoints)
    }

    /// Deterministic PRNG so screenshots, charts, and tests are reproducible.
    private struct SplitMix64 {
        var state: UInt64
        mutating func nextDouble() -> Double {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z = z ^ (z >> 31)
            return Double(z >> 11) / Double(1 << 53)
        }
    }

    private static func generateRealisticEpochs(startDate: Date, count: Int, seed: UInt64) -> [SleepEpoch] {
        var rng = SplitMix64(state: seed)
        var epochs: [SleepEpoch] = []
        epochs.reserveCapacity(count)

        // Generate realistic 90-minute ultradian sleep cycles (180 epochs per cycle).
        var index = 0
        while index < count {
            let progress = Double(index) / Double(max(1, count))
            let cyclePos = Double(index % 180) / 180.0
            let stage: SleepStage
            let runEpochs: Int

            if index < 14 {
                // Initial sleep onset latency (~7 min awake)
                stage = .awake
                runEpochs = min(14 - index, 14)
            } else if index > count - 10 {
                // Final wake transition
                stage = .awake
                runEpochs = count - index
            } else if cyclePos < 0.16 {
                stage = .core
                runEpochs = Int(16 + rng.nextDouble() * 14)
            } else if cyclePos < 0.50 {
                // Deep sleep is heaviest in first half of night
                if progress < 0.58 || rng.nextDouble() < 0.25 {
                    stage = .deep
                    runEpochs = Int((progress < 0.45 ? 36 : 22) + rng.nextDouble() * 18)
                } else {
                    stage = .core
                    runEpochs = Int(20 + rng.nextDouble() * 16)
                }
            } else if cyclePos < 0.72 {
                stage = .core
                runEpochs = Int(18 + rng.nextDouble() * 14)
            } else if cyclePos < 0.94 {
                // REM sleep expands in later cycles
                stage = .rem
                runEpochs = Int((progress > 0.45 ? 28 : 16) + rng.nextDouble() * 16)
            } else {
                // Brief inter-cycle micro-awakening or light transition
                stage = rng.nextDouble() < 0.55 ? .awake : .core
                runEpochs = Int(3 + rng.nextDouble() * 5)
            }

            let clampedRun = min(runEpochs, count - index)
            for offset in 0..<clampedRun {
                let s = startDate.addingTimeInterval(TimeInterval((index + offset) * 30))
                let e = s.addingTimeInterval(30)
                epochs.append(SleepEpoch(startDate: s, endDate: e, stage: stage))
            }
            index += clampedRun
        }

        return epochs
    }

    private static func generateRealisticVitals(
        startDate: Date,
        endDate: Date,
        avgHR: Double,
        minHR: Double,
        avgHRV: Double,
        respRate: Double,
        tempDeviation: Double,
        spo2: Double,
        seed: UInt64
    ) -> SleepVitals {
        var rng = SplitMix64(state: seed ^ 0x5A5A5A5A)
        let duration = max(3600, endDate.timeIntervalSince(startDate))

        var hrSamples: [VitalSamplePoint] = []
        var hrvSamples: [VitalSamplePoint] = []
        var respSamples: [VitalSamplePoint] = []
        var spo2Samples: [VitalSamplePoint] = []

        // 15-minute intervals for heart rate (~30 samples/night)
        var offset: TimeInterval = 900
        while offset < duration - 300 {
            let ts = startDate.addingTimeInterval(offset)
            let progress = offset / duration
            // Natural overnight dip reaching minimum around 60% into the night
            let dip = sin(progress * .pi)
            let hr = max(minHR, avgHR + (1.0 - dip) * 4.0 - dip * 3.0 + (rng.nextDouble() - 0.5) * 2.4)
            hrSamples.append(VitalSamplePoint(timestamp: ts, value: (hr * 10).rounded() / 10))
            offset += 900
        }

        // 60-minute intervals for HRV, Respiratory Rate, and SpO2
        var hourly: TimeInterval = 1800
        while hourly < duration - 600 {
            let ts = startDate.addingTimeInterval(hourly)
            let hrv = avgHRV + (rng.nextDouble() - 0.5) * 14.0
            let resp = respRate + (rng.nextDouble() - 0.5) * 0.9
            let o2 = min(100.0, max(95.0, spo2 + (rng.nextDouble() - 0.5) * 0.8))
            hrvSamples.append(VitalSamplePoint(timestamp: ts, value: (hrv * 10).rounded() / 10))
            respSamples.append(VitalSamplePoint(timestamp: ts, value: (resp * 10).rounded() / 10))
            spo2Samples.append(VitalSamplePoint(timestamp: ts, value: (o2 * 10).rounded() / 10))
            hourly += 3600
        }

        let tempSample = VitalSamplePoint(
            timestamp: startDate.addingTimeInterval(duration * 0.5),
            value: tempDeviation
        )

        return SleepVitals(
            averageHeartRateBPM: avgHR,
            minimumHeartRateBPM: minHR,
            averageHRVSDNNms: avgHRV,
            averageRespiratoryRateBrPM: respRate,
            temperatureDeviationCelsius: tempDeviation,
            averageSpO2Percent: spo2,
            heartRateSamples: hrSamples,
            hrvSamples: hrvSamples,
            respiratoryRateSamples: respSamples,
            temperatureSamples: [tempSample],
            spo2Samples: spo2Samples
        )
    }

    private static func serializeInsightsJSON(sessions: [SleepSession]) -> String {
        let iso = ISO8601DateFormatter()
        let sessionObjects: [[String: Any]] = sessions.map { session in
            let sampleEpochs = session.epochs.prefix(12).map { epoch -> [String: Any] in
                [
                    "start_time": iso.string(from: epoch.startDate),
                    "end_time": iso.string(from: epoch.endDate),
                    "duration_seconds": Int(epoch.duration),
                    "stage": epoch.stage.rawValue
                ]
            }
            return [
                "id": session.id,
                "night_key": session.nightKey,
                "start_time": iso.string(from: session.startDate),
                "end_time": iso.string(from: session.endDate),
                "epoch_seconds": 30,
                "total_epochs": session.epochs.count,
                "sleep_score": session.sleepScore,
                "readiness_summary": session.readinessSummary ?? "",
                "vitals": [
                    "average_heart_rate_bpm": session.vitals.averageHeartRateBPM ?? 0,
                    "minimum_heart_rate_bpm": session.vitals.minimumHeartRateBPM ?? 0,
                    "average_hrv_ms": session.vitals.averageHRVSDNNms ?? 0,
                    "average_respiratory_rate": session.vitals.averageRespiratoryRateBrPM ?? 0,
                    "temperature_deviation_c": session.vitals.temperatureDeviationCelsius ?? 0,
                    "average_spo2_percent": session.vitals.averageSpO2Percent ?? 0
                ],
                "epochs_preview_first_12": sampleEpochs
            ]
        }

        let envelope: [String: Any] = [
            "tool": "get_insights",
            "resource": "https://mcp.orionsleep.com",
            "protocol_version": OrionMCPClient.protocolVersion,
            "mode": "demo_preloaded",
            "sessions_count": sessions.count,
            "sessions": sessionObjects
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: envelope, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let string = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return string
    }

    private static let nightKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
