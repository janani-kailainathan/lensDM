import Foundation

enum Format {
    /// 48200 → "48K", 1240 → "1.2K", 3_100_000 → "3.1M" (as in the prototype).
    static func compact(_ n: Int) -> String {
        func trim(_ s: String) -> String { s.hasSuffix(".0") ? String(s.dropLast(2)) : s }
        switch n {
        case 1_000_000...: return trim(String(format: "%.1f", Double(n) / 1_000_000)) + "M"
        case 10_000...: return "\(Int((Double(n) / 1000).rounded()))K"
        case 1_000...: return trim(String(format: "%.1f", Double(n) / 1000)) + "K"
        default: return "\(n)"
        }
    }

    /// 75 → "1:15".
    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}
