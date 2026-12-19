import Foundation

// Settings that differ between a Debug build (when you press Run in Xcode)
// and a Release build (what goes to the App Store / TestFlight).
// "enum" with no cases = a namespace that can't be instantiated,
// like a Python module that only holds constants.
enum AppConfig {
    // "#if DEBUG" is decided when the app is compiled, not when it runs:
    // only one of the two lines ends up in the app. Xcode defines DEBUG
    // for the Debug configuration only (see "Active Compilation Conditions").
    #if DEBUG && targetEnvironment(simulator)
    // The iOS Simulator shares the Mac's network, so 127.0.0.1 is the Mac itself,
    // where uvicorn runs.
    static let serverURL = URL(string: "http://127.0.0.1:8000")!
    #elseif DEBUG
    // A real iPhone on the same Wi-Fi: 127.0.0.1 would be the phone itself, so we
    // use the Mac's name on the local network (System Settings → General → Sharing
    // → Local hostname). uvicorn must listen on the network: --host 0.0.0.0.
    // Plain http works only because Washy-Info.plist allows local network addresses.
    static let serverURL = URL(string: "http://Chriss-Mac.local:8000")!
    #else
    // TODO: replace with the real server address once the backend is deployed.
    // This placeholder does not exist, so a Release build can't load forecasts yet.
    static let serverURL = URL(string: "https://api.washy.example")!
    #endif
}
