import SwiftUI

@main
struct AntigravityRemoteApp: App {
    @State private var logger: DiagnosticLogStore
    @State private var router: TransportRouter
    @State private var apiClient: AGYProtocolClient
    @State private var panelController: OfficialPanelController

    init() {
        let logStore = DiagnosticLogStore()
        let transportRouter = TransportRouter(logger: logStore)
        let protocolClient = AGYProtocolClient(router: transportRouter)
        let panelCtrl = OfficialPanelController()

        _logger = State(initialValue: logStore)
        _router = State(initialValue: transportRouter)
        _apiClient = State(initialValue: protocolClient)
        _panelController = State(initialValue: panelCtrl)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(logger)
                .environment(router)
                .environment(apiClient)
                .environment(panelController)
        }
    }
}
