import Foundation

/// Frame rates offered in the UI. Display only: the BWF fix stores samples since midnight,
/// which does not depend on the frame rate, so the same import works for every project rate.
public enum FrameRate: Int, CaseIterable, Codable, Sendable, Identifiable {
    case fps24 = 24, fps25 = 25, fps50 = 50, fps60 = 60, fps120 = 120
    public var id: Int { rawValue }
    public var label: String { String(rawValue) }
    /// Digits needed for the frame field (120 fps needs three).
    var frameDigits: Int { rawValue >= 100 ? 3 : 2 }
}

public enum Timecode {
    /// Seconds since local midnight for a date.
    public static func secondsSinceMidnight(_ date: Date, calendar: Calendar = .current) -> Double {
        let start = calendar.startOfDay(for: date)
        return date.timeIntervalSince(start)
    }

    /// "HH:MM:SS:FF" for a position in seconds since midnight.
    public static func string(seconds: Double, fps: FrameRate) -> String {
        let s = max(0, seconds)
        let whole = Int(s.rounded(.down))
        let frames = Int(((s - Double(whole)) * Double(fps.rawValue)).rounded(.down))
        let h = (whole / 3600) % 24, m = (whole / 60) % 60, sec = whole % 60
        let ff = String(format: "%0\(fps.frameDigits)d", min(frames, fps.rawValue - 1))
        return String(format: "%02d:%02d:%02d:", h, m, sec) + ff
    }

    public static func string(date: Date, fps: FrameRate) -> String {
        string(seconds: secondsSinceMidnight(date), fps: fps)
    }

    /// "HH:MM:SS" duration.
    public static func duration(_ seconds: Double) -> String {
        let t = max(0, Int(seconds.rounded(.down)))
        return String(format: "%02d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60)
    }
}
