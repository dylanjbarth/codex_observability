import Foundation

enum TokenFormatter {
    static func compact(_ value: Int) -> String {
        let absolute = Double(abs(value))
        let sign = value < 0 ? "-" : ""

        switch absolute {
        case 1_000_000_000...:
            return String(format: "%@%.1fB", sign, absolute / 1_000_000_000)
        case 1_000_000...:
            return String(format: "%@%.1fM", sign, absolute / 1_000_000)
        case 1_000...:
            return String(format: "%@%.1fk", sign, absolute / 1_000)
        default:
            return "\(value)"
        }
    }

    static func full(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic))
    }
}
