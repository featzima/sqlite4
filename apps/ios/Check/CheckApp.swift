import SwiftUI

/// Compares the library's answers with SQLite's and shows the outcome. tests/phones.sh reads it from standard output.
@main
struct CheckApp: App {
    @State private var outcomes: [Outcome] = []
    @State private var seconds = 0.0

    var body: some Scene {
        WindowGroup {
            VStack(alignment: .leading, spacing: 12) {
                Text("The library from Swift, against SQLite 3.55.0").font(.headline)
                Text("iOS \(UIDevice.current.systemVersion), pages of \(getpagesize() / 1024) KiB")
                Divider()
                if outcomes.isEmpty { ProgressView() }
                ForEach(outcomes) { Text($0.text) }
                if !outcomes.isEmpty {
                    Divider()
                    Text("Total: \(total)").bold()
                    Text(String(format: "%.1f seconds", seconds))
                }
                Spacer()
            }
            .padding()
            .task {
                let start = Date()
                outcomes = await Task.detached { Check.run() }.value
                seconds = Date().timeIntervalSince(start)
                outcomes.forEach { print($0.text) }
                print("TOTAL \(total)")
                fflush(stdout)
            }
        }
    }

    private var total: String {
        "\(outcomes.map(\.lines).reduce(0, +)) lines, \(outcomes.map(\.wrong).reduce(0, +)) differ"
    }
}
