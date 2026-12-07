import SwiftUI

@main
struct AntigravityRemoteApp: App {
    @StateObject private var connectionManager: ConnectionManager
    @StateObject private var apiClient: AntigravityAPIClient

    init() {
        let manager = ConnectionManager()
        _connectionManager = StateObject(wrappedValue: manager)
        _apiClient = StateObject(wrappedValue: AntigravityAPIClient(connectionManager: manager))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(connectionManager)
                .environmentObject(apiClient)
        }
    }
}
