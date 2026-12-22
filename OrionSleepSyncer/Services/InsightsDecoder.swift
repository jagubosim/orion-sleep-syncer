import Foundation

public enum InsightsDecoderError: Error, LocalizedError, Sendable {
    case invalidJSON
    case noSessionsFound

    public var errorDescription: String? {
        switch self {
        case .invalidJSON:
            return "The get_insights payload is not valid JSON."
        case .noSessionsFound:
            return "No sleep sessions were found in the get_insights response."
        }
    }
}

public enum InsightsDecoder {
    public static func decodeSessions(from data: Data) throws -> [SleepSession] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw InsightsDecoderError.invalidJSON
        }

        let rawSessionDicts = extractSessionDictionaries(from: root)
        guard !rawSessionDicts.isEmpty else {
            throw InsightsDecoderError.noSessionsFound
        }

        let sessions = rawSessionDicts.enumerated().compactMap { index, dict in
            parseSession(dict, fallbackIndex: index)
        }

        guard !sessions.isEmpty else {
            throw InsightsDecoderError.noSessionsFound
        }

        return sessions.sorted { $0.endDate > $1.endDate }
    }

    // MARK: - Container Extraction

    private static func extractSessionDictionaries(from root: Any) -> [[String: Any]] {
        if let array = root as? [[String: Any]] {
            return array
        }
        guard let dict = root as? [String: Any] else { return [] }

        for key in ["sessions", "nights", "sleep_sessions", "insights", "items", "records"] {
            if let array = dict[key] as? [[String: Any]], !array.isEmpty {
                return array
            }
        }

        if let dataDict = dict["data"] as? [String: Any] {
            let nested = extractSessionDictionaries(from: dataDict)
            if !nested.isEmpty { return nested }
        }
        if let resultDict = dict["result"] as? [String: Any] {
            let nested = extractSessionDictionaries(from: resultDict)
            if !nested.isEmpty { return nested }
        }

        // Single-session payload
        if dict["epochs"] != nil || dict["sleep_stages"] != nil || dict["stages"] != nil || dict["hypnogram"] != nil {
            return [dict]
        }

        return []
    }

    // MARK: - Session Parsing

    private static func parseSession(_ dict: [String: Any], fallbackIndex: Int) -> SleepSession? {
        let rawEpochs = (dict["epochs"] as? [[String: Any]])
            ?? (dict["sleep_stages"] as? [[String: Any]])
            ?? (dict["stages"] as? [[String: Any]])
            ?? (dict["hypnogram"] as? [[String: Any]])
            ?? []

        let defaultEpochSeconds = doubleValue(dict["epoch_seconds"])
            ?? doubleValue(dict["epoch_duration_seconds"])
            ?? 30.0

        let epochs = parseEpochs(rawEpochs, defaultDuration: defaultEpochSeconds)

        let parsedStart = parseDate(
            dict["start_time"] ?? dict["start_date"] ?? dict["bedtime"] ?? dict["start"] ?? dict["sleep_start"]
        ) ?? epochs.first?.startDate

        let parsedEnd = parseDate(
            dict["end_time"] ?? dict["end_date"] ?? dict["wake_time"] ?? dict["end"] ?? dict["sleep_end"]
        ) ?? epochs.last?.endDate

        guard let startDate = parsedStart, let endDate = parsedEnd, endDate >= startDate else {
            return nil
        }

        let nightKey = (dict["night_key"] as? String)
            ?? (dict["date"] as? String)
            ?? (dict["night"] as? String)
            ?? Self.nightKeyFormatter.string(from: endDate)

        let sessionID = (dict["id"] as? String)
            ?? (dict["session_id"] as? String)
            ?? "orion-\(nightKey)-\(fallbackIndex)"

        let score = intValue(dict["sleep_score"] ?? dict["score"] ?? dict["readiness_score"])
            ?? estimateScore(from: epochs)

        let summary = (dict["readiness_summary"] as? String)
            ?? (dict["summary"] as? String)
            ?? (dict["insight"] as? String)

        let vitalsDict = (dict["vitals"] as? [String: Any])
            ?? (dict["biometrics"] as? [String: Any])
            ?? dict
        let vitals = parseVitals(vitalsDict, sessionMidpoint: startDate.addingTimeInterval(endDate.timeIntervalSince(startDate) / 2))

        let source = (dict["source"] as? String) ?? "orion-mcp"

        return SleepSession(
            id: sessionID,
            nightKey: nightKey,
            startDate: startDate,
            endDate: endDate,
            sleepScore: max(0, min(100, score)),
            readinessSummary: summary,
            epochs: epochs,
            vitals: vitals,
            source: source
        )
    }

    private static func parseEpochs(_ rawEpochs: [[String: Any]], defaultDuration: TimeInterval) -> [SleepEpoch] {
        var epochs: [SleepEpoch] = []
        epochs.reserveCapacity(rawEpochs.count)

        for item in rawEpochs {
            guard let start = parseDate(item["start_time"] ?? item["start"] ?? item["timestamp"] ?? item["t"]) else {
                continue
            }
            let duration = doubleValue(item["duration_seconds"] ?? item["duration"]) ?? defaultDuration
            let end = parseDate(item["end_time"] ?? item["end"]) ?? start.addingTimeInterval(duration)
            let rawStage = stringValue(item["stage"] ?? item["state"] ?? item["label"] ?? item["value"]) ?? "core"
            let stage = SleepStage.fromOrionLabel(rawStage)

            if end > start {
                epochs.append(SleepEpoch(startDate: start, endDate: end, stage: stage))
            }
        }

        return epochs.sorted { $0.startDate < $1.startDate }
    }

    private static func parseVitals(_ dict: [String: Any], sessionMidpoint: Date) -> SleepVitals {
        let hrSamples = parseVitalSeries(dict["heart_rate_samples"] ?? dict["hr_samples"] ?? dict["heart_rate_series"])
        let hrvSamples = parseVitalSeries(dict["hrv_samples"] ?? dict["hrv_sdnn_samples"] ?? dict["hrv_series"])
        let respSamples = parseVitalSeries(dict["respiratory_rate_samples"] ?? dict["resp_rate_samples"] ?? dict["respiratory_series"])
        let tempSamples = parseVitalSeries(dict["temperature_samples"] ?? dict["wrist_temperature_samples"])
        let spo2Samples = parseVitalSeries(dict["spo2_samples"] ?? dict["blood_oxygen_samples"])

        let avgHR = doubleValue(dict["average_heart_rate_bpm"] ?? dict["avg_heart_rate"] ?? dict["heart_rate_avg"] ?? dict["heart_rate"])
            ?? average(of: hrSamples)
        let minHR = doubleValue(dict["minimum_heart_rate_bpm"] ?? dict["min_heart_rate"] ?? dict["resting_heart_rate"])
            ?? hrSamples.map(\.value).min()
        let avgHRV = doubleValue(dict["average_hrv_ms"] ?? dict["hrv_sdnn_ms"] ?? dict["avg_hrv"] ?? dict["hrv"])
            ?? average(of: hrvSamples)
        let avgResp = doubleValue(dict["average_respiratory_rate"] ?? dict["respiratory_rate_brpm"] ?? dict["resp_rate"])
            ?? average(of: respSamples)
        let tempDev = doubleValue(dict["temperature_deviation_c"] ?? dict["wrist_temperature_deviation_c"] ?? dict["temperature_deviation"])
            ?? average(of: tempSamples)
        let avgSpO2 = doubleValue(dict["average_spo2_percent"] ?? dict["spo2_percent"] ?? dict["spo2"])
            ?? average(of: spo2Samples)

        // If the server only returned overnight summary values without dense series, synthesize a single anchor sample at midpoint for HealthKit writing.
        let finalHR = !hrSamples.isEmpty ? hrSamples : (avgHR.map { [VitalSamplePoint(timestamp: sessionMidpoint, value: $0)] } ?? [])
        let finalHRV = !hrvSamples.isEmpty ? hrvSamples : (avgHRV.map { [VitalSamplePoint(timestamp: sessionMidpoint, value: $0)] } ?? [])
        let finalResp = !respSamples.isEmpty ? respSamples : (avgResp.map { [VitalSamplePoint(timestamp: sessionMidpoint, value: $0)] } ?? [])
        let finalTemp = !tempSamples.isEmpty ? tempSamples : (tempDev.map { [VitalSamplePoint(timestamp: sessionMidpoint, value: $0)] } ?? [])
        let finalSpO2 = !spo2Samples.isEmpty ? spo2Samples : (avgSpO2.map { [VitalSamplePoint(timestamp: sessionMidpoint, value: $0)] } ?? [])

        return SleepVitals(
            averageHeartRateBPM: avgHR,
            minimumHeartRateBPM: minHR,
            averageHRVSDNNms: avgHRV,
            averageRespiratoryRateBrPM: avgResp,
            temperatureDeviationCelsius: tempDev,
            averageSpO2Percent: avgSpO2,
            heartRateSamples: finalHR,
            hrvSamples: finalHRV,
            respiratoryRateSamples: finalResp,
            temperatureSamples: finalTemp,
            spo2Samples: finalSpO2
        )
    }

    private static func parseVitalSeries(_ raw: Any?) -> [VitalSamplePoint] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let ts = parseDate(item["timestamp"] ?? item["time"] ?? item["t"] ?? item["date"]),
                  let value = doubleValue(item["value"] ?? item["v"] ?? item["bpm"] ?? item["ms"] ?? item["percent"]) else {
                return nil
            }
            return VitalSamplePoint(timestamp: ts, value: value)
        }.sorted { $0.timestamp < $1.timestamp }
    }

    // MARK: - Helpers

    private static func estimateScore(from epochs: [SleepEpoch]) -> Int {
        guard !epochs.isEmpty else { return 75 }
        let asleep = epochs.filter { $0.stage != .awake && $0.stage != .inBed }.reduce(0.0) { $0 + $1.duration }
        let hours = asleep / 3600.0
        let raw = 55.0 + min(38.0, (hours / 8.0) * 38.0)
        return max(40, min(98, Int(raw.rounded())))
    }

    private static func average(of samples: [VitalSamplePoint]) -> Double? {
        guard !samples.isEmpty else { return nil }
        return samples.map(\.value).reduce(0, +) / Double(samples.count)
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let d = raw as? Double { return Int(d.rounded()) }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String, let d = Double(s) { return Int(d.rounded()) }
        return nil
    }

    private static func stringValue(_ raw: Any?) -> String? {
        if let s = raw as? String { return s }
        if let i = raw as? Int { return String(i) }
        if let n = raw as? NSNumber { return n.stringValue }
        return nil
    }

    private static func parseDate(_ raw: Any?) -> Date? {
        if let number = doubleValue(raw) {
            // Heuristic: > 10^11 means milliseconds since epoch.
            let seconds = number > 100_000_000_000 ? number / 1000.0 : number
            return Date(timeIntervalSince1970: seconds)
        }
        guard let str = raw as? String else { return nil }
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        if let date = try? fractional.parse(str) { return date }
        let standard = Date.ISO8601FormatStyle(includingFractionalSeconds: false)
        if let date = try? standard.parse(str) { return date }
        return nil
    }

    private static let nightKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
