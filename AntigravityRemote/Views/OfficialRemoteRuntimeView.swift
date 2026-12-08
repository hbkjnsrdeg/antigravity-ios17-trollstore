import SwiftUI
import UIKit
import WebKit
import Observation

@MainActor
@Observable
final class OfficialPanelController {
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var isLoading: Bool = false
    var estimatedProgress: Double = 0
    var currentURL: URL?
    var pageTitle: String = ""
    var lastErrorMessage: String?

    weak var webView: WKWebView?
    private var lastRootURL: URL?

    func loadIfNeeded(_ url: URL, customHeaders: [String: String] = [:], force: Bool = false) {
        guard let webView else { return }
        if !force, lastRootURL == url, webView.url != nil {
            return
        }
        lastRootURL = url
        lastErrorMessage = nil
        var req = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30)
        for (k, v) in customHeaders where !k.isEmpty {
            req.setValue(v, forHTTPHeaderField: k)
        }
        webView.load(req)
    }

    func reload() {
        lastErrorMessage = nil
        if webView?.url != nil {
            webView?.reload()
        } else if let root = lastRootURL {
            loadIfNeeded(root, force: true)
        }
    }

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }

    func clearWebSession() {
        let store = WKWebsiteDataStore.default()
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
    }
}

struct OfficialRemoteRuntimeView: UIViewRepresentable {
    let url: URL
    let allowInsecureTLS: Bool
    let customHeaders: [String: String]
    let controller: OfficialPanelController
    let onTransportFailure: (String) -> Void

    private static let mobileSafariUA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    func makeCoordinator() -> Coordinator {
        Coordinator(
            controller: controller,
            allowInsecureTLS: allowInsecureTLS,
            onTransportFailure: onTransportFailure
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs

        // Inject lightweight native iOS viewport & tap-highlight polish
        let polishJS = """
        (function() {
            var style = document.createElement('style');
            style.innerHTML = 'html, body { -webkit-tap-highlight-color: transparent; overscroll-behavior-y: contain; }';
            if (document.head) { document.head.appendChild(style); }
        })();
        """
        let userScript = WKUserScript(source: polishJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        config.userContentController.addUserScript(userScript)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = Self.mobileSafariUA
        webView.scrollView.bounces = true
        webView.scrollView.keyboardDismissMode = .interactive

        let refresh = UIRefreshControl()
        refresh.addTarget(
            context.coordinator,
            action: #selector(Coordinator.handleRefresh(_:)),
            for: .valueChanged
        )
        webView.scrollView.refreshControl = refresh

        context.coordinator.observe(webView: webView)
        controller.webView = webView
        controller.loadIfNeeded(url, customHeaders: customHeaders, force: true)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.allowInsecureTLS = allowInsecureTLS
        context.coordinator.onTransportFailure = onTransportFailure
        controller.loadIfNeeded(url, customHeaders: customHeaders, force: false)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let controller: OfficialPanelController
        var allowInsecureTLS: Bool
        var onTransportFailure: (String) -> Void
        private var observations: [NSKeyValueObservation] = []

        init(
            controller: OfficialPanelController,
            allowInsecureTLS: Bool,
            onTransportFailure: @escaping (String) -> Void
        ) {
            self.controller = controller
            self.allowInsecureTLS = allowInsecureTLS
            self.onTransportFailure = onTransportFailure
        }

        func observe(webView: WKWebView) {
            observations = [
                webView.observe(\.canGoBack, options: [.new]) { [weak self] v, _ in
                    Task { @MainActor in self?.controller.canGoBack = v.canGoBack }
                },
                webView.observe(\.canGoForward, options: [.new]) { [weak self] v, _ in
                    Task { @MainActor in self?.controller.canGoForward = v.canGoForward }
                },
                webView.observe(\.isLoading, options: [.new]) { [weak self] v, _ in
                    Task { @MainActor in
                        self?.controller.isLoading = v.isLoading
                        if !v.isLoading { v.scrollView.refreshControl?.endRefreshing() }
                    }
                },
                webView.observe(\.estimatedProgress, options: [.new]) { [weak self] v, _ in
                    Task { @MainActor in self?.controller.estimatedProgress = v.estimatedProgress }
                },
                webView.observe(\.title, options: [.new]) { [weak self] v, _ in
                    Task { @MainActor in self?.controller.pageTitle = v.title ?? "" }
                },
                webView.observe(\.url, options: [.new]) { [weak self] v, _ in
                    Task { @MainActor in self?.controller.currentURL = v.url }
                }
            ]
        }

        @objc func handleRefresh(_ sender: UIRefreshControl) {
            Task { @MainActor in controller.reload() }
        }

        func webView(
            _ webView: WKWebView,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            if allowInsecureTLS,
               challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
               let trust = challenge.protectionSpace.serverTrust {
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                controller.lastErrorMessage = nil
                webView.scrollView.refreshControl?.endRefreshing()
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            handleError(error, webView: webView)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handleError(error, webView: webView)
        }

        private func handleError(_ error: Error, webView: WKWebView) {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
            Task { @MainActor in
                webView.scrollView.refreshControl?.endRefreshing()
                controller.lastErrorMessage = error.localizedDescription
                onTransportFailure(error.localizedDescription)
            }
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            guard let presenter = Self.topViewController() else {
                completionHandler()
                return
            }
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler() })
            presenter.present(alert, animated: true)
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            guard let presenter = Self.topViewController() else {
                completionHandler(false)
                return
            }
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
            presenter.present(alert, animated: true)
        }

        private static func topViewController() -> UIViewController? {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let keyWindow = scenes.flatMap { $0.windows }.first(where: \.isKeyWindow)
            var top = keyWindow?.rootViewController
            while let presented = top?.presentedViewController {
                top = presented
            }
            return top
        }
    }
}
