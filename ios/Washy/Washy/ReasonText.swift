import Foundation

// Turns the server's reason codes into Bulgarian sentences.
// The server only says WHAT happened ("rain_risk", 88, day 2);
// how to say it to the user is the app's job.
extension Reason {
    var text: String {
        switch code {
        case "freezing":
            return "Твърде студено (\(number(value, digits: 0))°C) – водата замръзва"
        case "rain_risk":
            return "\(number(value, digits: 0))% шанс за валеж \(whenText)"
        case "expected_precipitation_mm":
            return "Очакват се \(number(value, digits: 1)) мм валеж в следващите дни"
        case "wet_roads":
            return "Пътищата са мокри от скорошен валеж"
        case "salty_roads":
            return "Солени пътища след скорошен сняг (\(number(value, digits: 1)) см)"
        case "snow_ahead":
            return "Очаква се сняг \(whenText) – пътищата пак ще бъдат осолени"
        case "dust":
            return "Прах от Сахара \(whenText) (\(number(value, digits: 0)) µg/m³)"
        case "pollen":
            return "Много прашец \(whenText) – лепне по колата"
        case "strong_wind":
            return "Силен вятър – \(number(value, digits: 0)) км/ч"
        case "windy":
            return "Ветровито – \(number(value, digits: 0)) км/ч"
        case "dry_ahead":
            return "Сухо време в следващите дни"
        case "night_wash":
            return "Нощно миене – колата съхне по-бавно"
        case "limited_forecast":
            return "Прогнозата стига само \(number(value, digits: 0)) часа напред"
        case "too_late_today":
            return "За днес вече е късно"
        default:
            // A new code from the server that this app version doesn't know yet
            return code
        }
    }

    // SF Symbol shown next to the text
    var symbol: String {
        switch code {
        case "freezing": "thermometer.snowflake"
        case "rain_risk", "expected_precipitation_mm": "cloud.rain"
        case "wet_roads": "drop"
        case "salty_roads": "road.lanes"
        case "snow_ahead": "cloud.snow"
        case "dust": "sun.dust"
        case "pollen": "leaf"
        case "strong_wind", "windy": "wind"
        case "dry_ahead": "sun.max"
        case "night_wash": "moon"
        case "limited_forecast": "questionmark.circle"
        case "too_late_today": "clock"
        default: "info.circle"
        }
    }

    // daysAhead counts 24-hour blocks from the washing hour: 1 = the first 24 hours
    private var whenText: String {
        switch daysAhead {
        case nil, 1: "в първите 24 часа"
        case let n?: "на \(n)-ия ден след миенето"
        }
    }

    // 1.5 -> "1,5" (Bulgarian decimal comma); nil -> "?"
    private func number(_ value: Double?, digits: Int) -> String {
        guard let value else { return "?" }
        return value.formatted(
            .number.precision(.fractionLength(digits)).locale(Locale(identifier: "bg_BG"))
        )
    }
}
