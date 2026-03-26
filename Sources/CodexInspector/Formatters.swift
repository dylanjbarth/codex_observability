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

    static func compactTokens(_ value: Int) -> String {
        "\(compact(value)) tokens"
    }

    static func fullTokens(_ value: Int) -> String {
        "\(full(value)) tokens"
    }
}

enum CostFormatter {
    private static var currencyCode: String {
        Locale.autoupdatingCurrent.currency?.identifier ?? "USD"
    }

    static func compact(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else {
            return "--"
        }
        if value > 0 && value < 0.01 {
            return "<$0.01"
        }
        return value.formatted(.currency(code: currencyCode).precision(.fractionLength(2)))
    }

    static func full(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else {
            return "--"
        }
        return value.formatted(.currency(code: currencyCode).precision(.fractionLength(4)))
    }
}
