import SwiftUI
import WebKit
import AVKit
import AVFoundation

struct StreamPayload: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let referer: String
    let origin: String
}

struct ContentView: View {
    @State private var activeStream: StreamPayload?
    @State private var isLoading: Bool = false
    @State private var reloadTrigger: Int = 0
    @State private var cooldownUntil: Date = .distantPast

    var body: some View {
        ZStack(alignment: .top) {
            Color(red: 17/255, green: 17/255, blue: 24/255)
                .ignoresSafeArea()

            AniTaktWebView(
                isLoading: $isLoading,
                reloadTrigger: reloadTrigger,
                onStreamDetected: { payload in
                    guard activeStream == nil, Date() > cooldownUntil else { return }
                    activeStream = payload
                }
            )
            .ignoresSafeArea()

            if isLoading {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(Color(red: 139/255, green: 92/255, blue: 246/255))
                    .frame(height: 2)
                    .ignoresSafeArea(edges: .horizontal)
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .fullScreenCover(item: $activeStream, onDismiss: {
            cooldownUntil = Date().addingTimeInterval(4.0)
            reloadTrigger += 1
        }) { payload in
            ZStack(alignment: .topLeading) {
                NativeAVPlayerOverlay(payload: payload) { fallbackToWeb in
                    if fallbackToWeb {
                        cooldownUntil = Date().addingTimeInterval(15.0)
                    } else {
                        cooldownUntil = Date().addingTimeInterval(4.0)
                        reloadTrigger += 1
                    }
                    activeStream = nil
                }
                .ignoresSafeArea()

                Button {
                    cooldownUntil = Date().addingTimeInterval(4.0)
                    reloadTrigger += 1
                    activeStream = nil
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13, weight: .bold))
                        Text("Zurück")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.6))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                }
                .padding(.top, 16)
                .padding(.leading, 16)
            }
            .statusBarHidden(true)
            .persistentSystemOverlays(.hidden)
        }
    }
}

struct AniTaktWebView: UIViewRepresentable {
    @Binding var isLoading: Bool
    let reloadTrigger: Int
    let onStreamDetected: (StreamPayload) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.websiteDataStore = .default()

        let ucc = WKUserContentController()
        let script = WKUserScript(
            source: AdBlockRules.allFramesProtectionScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        ucc.addUserScript(script)
        ucc.add(context.coordinator, name: "streamDetected")
        config.userContentController = ucc

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = AdBlockRules.mobileUserAgent
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 17/255, green: 17/255, blue: 24/255, alpha: 1)
        webView.scrollView.backgroundColor = UIColor(red: 17/255, green: 17/255, blue: 24/255, alpha: 1)
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        context.coordinator.webView = webView

        // Compile native WebKit Content Blocker rule list before loading home URL
        let ruleJSON = AdBlockRules.buildContentRuleListJSON()
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "AniTaktAdBlockRules_v1",
            encodedContentRuleList: ruleJSON
        ) { ruleList, _ in
            DispatchQueue.main.async {
                if let ruleList = ruleList {
                    webView.configuration.userContentController.add(ruleList)
                }
                webView.load(URLRequest(url: AdBlockRules.homeURL))
            }
        }

        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.lastReloadTrigger != reloadTrigger {
            context.coordinator.lastReloadTrigger = reloadTrigger
            webView.reload()
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "streamDetected")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var parent: AniTaktWebView
        weak var webView: WKWebView?
        var lastReloadTrigger: Int = 0
        private var allowPlayerRedirectUntil: Date = .distantPast

        init(_ parent: AniTaktWebView) {
            self.parent = parent
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "streamDetected",
                  let dict = message.body as? [String: Any],
                  let urlStr = dict["url"] as? String,
                  AdBlockRules.isDirectPlayableStreamURL(urlStr),
                  let streamURL = URL(string: urlStr) else {
                return
            }
            let referer = (dict["referer"] as? String) ?? ""
            let origin = (dict["origin"] as? String) ?? ""

            // Immediately pause any WebView HTML5 media so audio doesn't double-play
            DispatchQueue.main.async { [weak self] in
                self?.webView?.pauseAllMediaPlayback(completionHandler: nil)
                self?.parent.onStreamDetected(StreamPayload(url: streamURL, referer: referer, origin: origin))
            }
        }

        // Hard-block 100% of popup windows / window.open / target="_blank" tabs
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            return nil
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }

            let scheme = (url.scheme ?? "").lowercased()
            if scheme != "http" && scheme != "https" && scheme != "about" && scheme != "blob" && scheme != "data" {
                decisionHandler(.cancel)
                return
            }

            if AdBlockRules.isAdURL(url) {
                decisionHandler(.cancel)
                return
            }

            // Allow iframe player loads (ads inside iframes are already blocked by WKContentRuleList)
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            if !isMainFrame {
                decisionHandler(.allow)
                return
            }

            let host = (url.host ?? "").lowercased()
            if AdBlockRules.isAnitaktHost(host) {
                let abs = url.absoluteString.lowercased()
                if abs.contains("/embed") || abs.contains("/r?") || abs.contains("/redirect") {
                    allowPlayerRedirectUntil = Date().addingTimeInterval(6.0)
                }
                decisionHandler(.allow)
                return
            }

            if AdBlockRules.isVerificationHost(host) {
                decisionHandler(.allow)
                return
            }

            if Date() <= allowPlayerRedirectUntil && AdBlockRules.isKnownHosterHost(host) {
                allowPlayerRedirectUntil = .distantPast
                decisionHandler(.allow)
                return
            }

            // Block every external main-frame hijack/ad redirect
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async { self.parent.isLoading = true }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async { self.parent.isLoading = false }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async { self.parent.isLoading = false }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async { self.parent.isLoading = false }
        }
    }
}

struct NativeAVPlayerOverlay: UIViewControllerRepresentable {
    let payload: StreamPayload
    let onFinish: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.allowsPictureInPicturePlayback = true
        vc.entersFullScreenWhenPlaybackBegins = false
        vc.exitsFullScreenWhenPlaybackEnds = false
        vc.showsPlaybackControls = true
        vc.view.backgroundColor = .black

        context.coordinator.playerVC = vc
        context.coordinator.startPlayback(useHeaders: true)
        return vc
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.cleanup()
    }

    final class Coordinator: NSObject {
        let parent: NativeAVPlayerOverlay
        weak var playerVC: AVPlayerViewController?
        private var statusObserver: NSKeyValueObservation?
        private var triedFallback = false

        init(_ parent: NativeAVPlayerOverlay) {
            self.parent = parent
        }

        func startPlayback(useHeaders: Bool) {
            cleanup()

            var headers: [String: String] = ["User-Agent": AdBlockRules.mobileUserAgent]
            if useHeaders {
                if !parent.payload.referer.isEmpty && !parent.payload.referer.lowercased().contains("anitakt.tv") {
                    headers["Referer"] = parent.payload.referer
                }
                if !parent.payload.origin.isEmpty && !parent.payload.origin.lowercased().contains("anitakt.tv") {
                    headers["Origin"] = parent.payload.origin
                }
            }

            let asset = AVURLAsset(url: parent.payload.url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
            let item = AVPlayerItem(asset: asset)
            let player = AVPlayer(playerItem: item)
            player.automaticallyWaitsToMinimizeStalling = true

            statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
                guard let self = self else { return }
                if item.status == .failed {
                    DispatchQueue.main.async {
                        if !self.triedFallback && useHeaders {
                            self.triedFallback = true
                            self.startPlayback(useHeaders: false)
                        } else {
                            self.parent.onFinish(true)
                        }
                    }
                }
            }

            playerVC?.player = player
            player.play()
        }

        func cleanup() {
            statusObserver?.invalidate()
            statusObserver = nil
            playerVC?.player?.pause()
            playerVC?.player = nil
        }
    }
}
