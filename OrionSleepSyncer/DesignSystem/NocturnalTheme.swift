import SwiftUI

public enum NocturnalTheme {
    public static let deepMidnight = Color(red: 0.024, green: 0.035, blue: 0.094)
    public static let twilightNavy = Color(red: 0.047, green: 0.075, blue: 0.173)
    public static let nebulaIndigo = Color(red: 0.145, green: 0.165, blue: 0.420)
    public static let auroraCyan = Color(red: 0.120, green: 0.560, blue: 0.780)
    public static let lunarViolet = Color(red: 0.380, green: 0.220, blue: 0.620)

    public static let stageDeep = Color(red: 0.39, green: 0.45, blue: 0.99)      // Indigo
    public static let stageCore = Color(red: 0.24, green: 0.74, blue: 0.98)      // Sapphire
    public static let stageREM = Color(red: 0.68, green: 0.54, blue: 0.99)       // Aurora Violet
    public static let stageAwake = Color(red: 0.99, green: 0.74, blue: 0.30)     // Lunar Amber
    public static let stageInBed = Color(red: 0.55, green: 0.66, blue: 0.85)

    public static let accentCyan = Color(red: 0.34, green: 0.79, blue: 0.99)
    public static let accentMint = Color(red: 0.24, green: 0.85, blue: 0.65)
    public static let accentAmber = Color(red: 0.99, green: 0.74, blue: 0.30)
    public static let accentRose = Color(red: 0.98, green: 0.45, blue: 0.56)

    public static func color(for stage: SleepStage) -> Color {
        switch stage {
        case .deep: return stageDeep
        case .core: return stageCore
        case .rem: return stageREM
        case .awake: return stageAwake
        case .inBed: return stageInBed
        }
    }

    public static func shortDate(_ date: Date) -> String {
        shortDateFormatter.string(from: date)
    }

    public static func mediumDate(_ date: Date) -> String {
        mediumDateFormatter.string(from: date)
    }

    public static func clockTime(_ date: Date) -> String {
        clockTimeFormatter.string(from: date)
    }

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return f
    }()

    private static let mediumDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE, MMM d, yyyy"
        return f
    }()

    private static let clockTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f
    }()
}
