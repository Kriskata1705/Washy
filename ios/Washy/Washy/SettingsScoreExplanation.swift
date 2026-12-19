import SwiftUI

// "Как се изчислява оценката": the Wash Score rules in plain words (Bulgarian, English in Localizable.xcstrings).
// The same rules as README.md ("How the Wash Score works") and the server's
// backend/app/services/wash_score.py. If those change, change this text too.
struct ScoreExplanationView: View {
    // One line of the penalty table: what happens and how many points it costs.
    // A small struct instead of a tuple, so ForEach can tell the rows apart (id).
    private struct Penalty: Identifiable {
        let symbol: String
        // LocalizedStringKey: the literals below are translated when shown by Text/Label
        let text: LocalizedStringKey
        let points: LocalizedStringKey
        var id: String { symbol }
    }

    private let penalties = [
        Penalty(symbol: "cloud.rain", text: "Дъжд в следващите 5 дни (по-близките дни тежат повече)", points: "до −70"),
        Penalty(symbol: "drop", text: "Колко милиметра дъжд се очакват", points: "до −20"),
        Penalty(symbol: "road.lanes", text: "Валяло е в последните 6 часа (мокри, кални пътища)", points: "−10"),
        Penalty(symbol: "snowflake", text: "Сняг в последните 48 часа (сол и киша по пътищата)", points: "−15"),
        Penalty(symbol: "cloud.snow", text: "Сняг до 48 часа след миенето (пътищата пак се солят)", points: "−10"),
        Penalty(symbol: "aqi.medium", text: "Сахарски прах до 48 часа след миенето", points: "−10 / −20"),
        Penalty(symbol: "wind", text: "Вятър над 20 / 30 км/ч (навява прах)", points: "−5 / −10"),
        Penalty(symbol: "moon.stars", text: "Нощен час (съхне по-бавно, сутрин има роса)", points: "−5"),
        Penalty(symbol: "thermometer.snowflake", text: "Температура 0 °C или по-ниска", points: "оценка 0"),
    ]

    var body: some View {
        List {
            Section {
                Text("За всеки час започваме от 100 точки и вадим точки за всичко, което би изцапало колата скоро след миенето. Колкото по-висока е оценката, толкова по-дълго колата ще остане чиста.")
            }

            Section("Какво намалява оценката") {
                ForEach(penalties) { penalty in
                    // LabeledContent: the reason on the left, the points on the right
                    LabeledContent {
                        Text(penalty.points)
                            .monospacedDigit()
                    } label: {
                        Label(penalty.text, systemImage: penalty.symbol)
                    }
                }
            }

            Section("Оценката на деня") {
                Text("Оценката на деня е тази на най-добрия му час – него ти показваме като „Най-добре в …“. Гледаме само часовете, които си избрал в Настройки.")
                Text("Последните дни от седмицата са далеч напред и прогнозата за тях е по-несигурна, затова никога не ги избираме за „най-добрия ден“.")
            }

            Section("Цветовете") {
                ColorRow(color: scoreColor(80), title: "75 и повече", word: "Отличен ден")
                ColorRow(color: scoreColor(60), title: "От 50 до 74", word: "Добър ден")
                ColorRow(color: scoreColor(30), title: "Под 50", word: "Слаб ден")
            }
        }
        .navigationTitle("Как се изчислява")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// A coloured dot, the score range and its word
private struct ColorRow: View {
    let color: Color
    let title: LocalizedStringKey
    let word: LocalizedStringKey

    var body: some View {
        LabeledContent {
            Text(word)
        } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: "circle.fill")
                    .foregroundStyle(color)
            }
        }
    }
}

#Preview {
    NavigationStack {
        ScoreExplanationView()
    }
}
