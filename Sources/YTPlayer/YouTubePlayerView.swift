import AppKit
import SwiftUI
import WebKit

struct YouTubePlayerView: NSViewRepresentable {
    let request: VideoRequest
    let model: PlayerModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.userContentController.add(context.coordinator, name: "player")
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.underPageBackgroundColor = .black
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        context.coordinator.webView = webView
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if request != context.coordinator.loadedRequest {
            context.coordinator.load(request, in: webView)
        }
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "player")
        coordinator.stop()
        webView.pauseAllMediaPlayback {}
        webView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        private static let stateNames = [-1: "UNSTARTED", 0: "ENDED", 1: "PLAYING", 2: "PAUSED", 3: "BUFFERING", 5: "CUED"]

        let model: PlayerModel
        weak var webView: WKWebView?
        var loadedRequest: VideoRequest?
        private var watchdog: Task<Void, Never>?
        private let origin = "https://" + (Bundle.main.bundleIdentifier ?? "local.yt-player.YTPlayer").lowercased()

        init(model: PlayerModel) { self.model = model }

        func load(_ request: VideoRequest, in webView: WKWebView) {
            loadedRequest = request
            Log.event("load id=\(request.id) start=\(request.start)")
            webView.loadHTMLString(Self.html(for: request, origin: origin), baseURL: URL(string: origin + "/"))
            watchdog?.cancel()
            watchdog = Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { return }
                Log.event("watchdog")
                self?.model.fail("Player failed to load (check network).")
            }
        }

        func stop() {
            watchdog?.cancel()
            watchdog = nil
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame,
                  let body = message.body as? [String: Any], let event = body["event"] as? String else { return }
            let data = body["data"] as? Int
            switch event {
            case "state":
                let state = data ?? -2
                Log.event("state=\(Self.stateNames[state] ?? String(state))")
                if state == 1 { didStartPlaying() }
            case "error":
                stop()
                let code = data ?? -1
                Log.event("error=\(code)")
                model.fail(Self.message(forErrorCode: code))
            case "ready":
                Log.event("ready")
                // Once the player is up, a live premiere, consent prompt or pre-roll ad may legitimately delay PLAYING.
                if !model.smokeTest { stop() }
            case "apiLoadError", "jsError":
                let data = (body["data"] as? String ?? "").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
                Log.event("event=\(event) data=\(data.prefix(200))")
            default:
                break
            }
        }

        private func didStartPlaying() {
            stop()
            guard model.smokeTest else { return }
            if let window = webView?.window { Self.dump(window) }
            exit(0)
        }

        private static func message(forErrorCode code: Int) -> String {
            switch code {
            case 2, 100, 101, 150: "This video can't be played here (not found, or embedding is disabled)."
            default: "Player error \(code)."
            }
        }

        private static func dump(_ window: NSWindow) {
            let style = window.styleMask
            let buttonsHidden = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .allSatisfy { window.standardWindowButton($0)?.isHidden ?? true }
            Log.event("window titled=\(style.contains(.titled)) resizable=\(style.contains(.resizable)) fullSize=\(style.contains(.fullSizeContentView)) buttonsHidden=\(buttonsHidden) level=\(window.level.rawValue) frame=\(NSStringFromRect(window.frame))")
            guard let content = window.contentView else { return }
            func hit(_ x: CGFloat, _ y: CGFloat) -> String {
                let point = content.convert(NSPoint(x: x, y: y), to: content.superview)
                return content.hitTest(point).map { String(describing: type(of: $0)) } ?? "nil"
            }
            let b = content.bounds
            let top = content.isFlipped ? 10 : b.maxY - 10
            Log.event("hitTest top=\(hit(b.midX, top)) centre=\(hit(b.midX, b.midY))")
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.targetFrame?.isMainFrame ?? true, let url = action.request.url else { return .allow }
            if url.absoluteString == origin + "/" { return .allow }
            if action.navigationType == .linkActivated { Self.openExternally(url) }
            return .cancel
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url { Self.openExternally(url) }
            return nil
        }

        private static func openExternally(_ url: URL) {
            guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
            NSWorkspace.shared.open(url)
        }

        private static func html(for request: VideoRequest, origin: String) -> String {
            """
            <!doctype html><html><head><meta charset="utf-8">
            <meta name="referrer" content="strict-origin-when-cross-origin">
            <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}#p{position:absolute;inset:0;background:#000}</style>
            </head><body><div id="p"></div>
            <script>
            function post(o){window.webkit.messageHandlers.player.postMessage(o)}
            window.onerror=function(m){post({event:"jsError",data:String(m)})};
            function onYouTubeIframeAPIReady(){
              new YT.Player('p',{width:'100%',height:'100%',videoId:'\(request.id)',
                playerVars:{autoplay:1,playsinline:1,controls:1,rel:0,iv_load_policy:3,fs:1,disablekb:0,start:\(request.start),origin:'\(origin)',widget_referrer:'\(origin)'},
                events:{
                  onReady:function(e){post({event:"ready"});e.target.playVideo()},
                  onStateChange:function(e){post({event:"state",data:e.data})},
                  onError:function(e){post({event:"error",data:e.data})}}})}
            </script>
            <script src="https://www.youtube.com/iframe_api" onerror="post({event:'apiLoadError'})"></script>
            </body></html>
            """
        }
    }
}
