import Foundation
import Observation

@MainActor
@Observable
final class DiagnosticLogStore {
    private(set) var entries: [DiagnosticLogEntry] = []
    private let maxEntries = 300

    func log(_ level: DiagnosticLogEntry.Level, category: String, _ message: String) {
        let entry = DiagnosticLogEntry(
            timestamp: Date(),
            level: level,
            category: category,
            message: message
        )
        entries.insert(entry, at: 0)
        if entries.count > maxEntries {
            entries.removeLast(entries.count - maxEntries)
        }
    }

    func clear() {
        entries.removeAll()
    }
}
