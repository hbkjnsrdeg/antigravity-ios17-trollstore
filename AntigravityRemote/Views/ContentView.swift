import SwiftUI

struct ContentView: View {
    @Environment(TransportRouter.self) private var router
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            SessionsTabView()
                .tabItem {
                    Label("工作台", systemImage: "terminal.fill")
                }
                .tag(0)

            RoutesTabView()
                .tabItem {
                    Label("节点池", systemImage: "arrow.triangle.branch")
                }
                .tag(1)

            BonjourScannerView()
                .tabItem {
                    Label("Bonjour", systemImage: "bonjour")
                }
                .tag(2)

            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape.fill")
                }
                .tag(3)
        }
        .onOpenURL { url in
            if router.importLink(url.absoluteString, activateImmediately: true) != nil {
                selectedTab = 0
            }
        }
    }
}
