import SwiftUI

// The intro shown once, on the first launch: 3 pages (what the score is,
// location, reminders). Permissions are asked on the page that explains them,
// and every permission can be skipped.
struct OnboardingView: View {
    // Called when the user finishes (or skips): the parent then hides this screen
    var onFinish: () -> Void

    @State private var page = 0
    // true while a permission dialog is open, so the button can't be tapped twice
    @State private var isAsking = false

    private let lastPage = 2

    var body: some View {
        ZStack {
            WeatherBackground(mood: WeatherMood(sky: .clear, isNight: true))

            VStack(spacing: 0) {
                // "Skip" is always available, except on the last page (it has "Започни")
                HStack {
                    Spacer()
                    if page < lastPage {
                        Button("Пропусни") { finish() }
                            .foregroundStyle(.white.opacity(0.85))
                            .padding()
                    }
                }
                .frame(minHeight: 44)

                // Swipeable pages with dots at the bottom
                TabView(selection: $page) {
                    scorePage.tag(0)
                    locationPage.tag(1)
                    remindersPage.tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .indexViewStyle(.page(backgroundDisplayMode: .always))
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Pages

    private var scorePage: some View {
        page(title: "Кога да измиеш колата",
             text: "Washy гледа дъжда, мокрите и осолени пътища, праха и вятъра и дава оценка от 0 до 100 за всеки ден и час. Колкото по-висока, толкова по-добре за миене.") {
            ScoreRing(score: 82, isWashable: true)
        } buttons: {
            primaryButton("Продължи") { next() }
        }
    }

    private var locationPage: some View {
        page(title: "Локация",
             text: "Използваме я само за да покажем прогнозата за мястото, където си. Ако не искаш, можеш да избереш град ръчно по-късно.") {
            icon("location.fill")
        } buttons: {
            primaryButton("Разреши локация") { askForLocation() }
            secondaryButton("По-късно") { next() }
        }
    }

    private var remindersPage: some View {
        page(title: "Напомняния",
             text: "Ще ти кажем вечерта преди добър ден за миене и когато колата е станала мръсна. Можеш да ги промениш по всяко време в Настройки.") {
            icon("bell.badge.fill")
        } buttons: {
            primaryButton("Включи напомняния") { askForNotifications() }
            secondaryButton("Не сега") { finish() }
        }
    }

    // MARK: - Building blocks

    // The shared layout of one page. "@ViewBuilder" lets the caller write
    // several views inside the braces, like children in HTML.
    private func page<Art: View, Buttons: View>(
        title: LocalizedStringKey, text: LocalizedStringKey,   // LocalizedStringKey: literals get translated
        @ViewBuilder art: () -> Art,
        @ViewBuilder buttons: () -> Buttons
    ) -> some View {
        // ScrollView so everything stays reachable at the biggest text sizes
        ScrollView {
            VStack(spacing: 24) {
                art().padding(.top, 8)
                Text(title)
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(text)
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.9))
                VStack(spacing: 12) { buttons() }
                    .padding(.top, 8)
            }
            .padding(.horizontal, 28)
            // room for the page dots
            .padding(.bottom, 56)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 64))
            .padding(36)
            .background(.black.opacity(0.3), in: Circle())
            .accessibilityHidden(true)
    }

    private func primaryButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(.blue)
        .disabled(isAsking)
    }

    private func secondaryButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .controlSize(.large)
            .foregroundStyle(.white.opacity(0.9))
            .disabled(isAsking)
    }

    // MARK: - Actions

    private func next() {
        withAnimation { page = min(page + 1, lastPage) }
    }

    // Asking for location: iOS shows its dialog when we request a location
    // for the first time. Whatever the answer, we just continue; the home screen
    // asks again and handles "denied" itself.
    private func askForLocation() {
        isAsking = true
        Task {
            _ = try? await LocationService().currentLocation(timeout: .seconds(60))
            isAsking = false
            next()
        }
    }

    // Allowed: turn both reminders on (the same settings as in Настройки).
    // Refused: leave them off.
    private func askForNotifications() {
        isAsking = true
        Task {
            if await NotificationScheduler.requestAuthorization() {
                UserDefaults.standard.set(true, forKey: SettingsKey.notifyGoodDay)
                UserDefaults.standard.set(true, forKey: SettingsKey.notifyDirty)
            }
            isAsking = false
            finish()
        }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: SettingsKey.hasSeenOnboarding)
        onFinish()
    }
}

#Preview {
    OnboardingView(onFinish: {})
}
