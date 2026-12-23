import AppKit
import WebKit

@MainActor
final class EmbedBackend: NSObject, PlayerBackend, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    private static let stateNames = [-1: "UNSTARTED", 0: "ENDED", 1: "PLAYING", 2: "PAUSED", 3: "BUFFERING", 5: "CUED"]

    let state = PlaybackState()
    var onEvent: (@MainActor (PlayerEvent) -> Void)?
    var view: NSView { webView }
    /// A cued video's first click has to come through `play()`: one that reached the page would start it with nothing asked here, and a seek before PLAYING would then cancel it.
    var ownsContentClick: Bool { cuedID != nil && !state.isPlaying }
    private let webView: WKWebView
    private let origin = "https://" + (Bundle.main.bundleIdentifier ?? "ytplayer").lowercased()
    /// The IFrame API may answer `getVolume()` with the old level right after `setVolume`, so a carried level, or one set while loading, wins over the one `ready` reports.
    private var carriedVolume: Double?
    private var iframeFact: (iframe: Bool, controls: String)?
    /// Poll replies from before a seek lands would move the slider back, so they are ignored until one is near the target or the deadline passes.
    private var pendingSeek: (target: Double, deadline: Date)?
    /// Set from a paused load until the first PLAYING; meanwhile the app's own position counts, not the page's, and `isPlaying` says what was asked for, until the page reports a pause or the end.
    private var cuedID: String?
    /// A hidden or covered page is suspended by WebKit, and its own messages, the end of the video included, stop until native code touches it; this asks the page to post its time once a second, which wakes it.
    private var wakeTask: Task<Void, Never>?

    override init() {
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        webView = WKWebView(frame: .zero, configuration: config)
        webView.underPageBackgroundColor = .black
        super.init()
        config.userContentController.add(self, name: "player")
        config.userContentController.addUserScript(WKUserScript(source: Self.hideEmbedChrome, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    func load(_ start: PlayerStart) {
        carriedVolume = start.volume
        if let volume = start.volume { state.volume = volume }
        state.isMuted = start.muted
        state.currentTime = start.position
        state.isPaused = start.paused
        cuedID = start.paused ? start.request.id : nil
        wakeTask?.cancel()
        wakeTask = nil
        webView.loadHTMLString(Self.html(for: start, origin: origin), baseURL: URL(string: origin + "/"))
    }

    func play() {
        state.isPlaying = true
        if cuedID != nil { state.isPaused = false }
        run("ytp.playVideo()")
    }

    func pause() {
        state.isPlaying = false
        if cuedID != nil { state.isPaused = true }
        run("ytp.pauseVideo()")
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        if let cuedID {
            guard !state.isLoading else { return }
            state.currentTime = max(0, seconds)
            let time = String(format: "%.3f", state.currentTime)
            // `seekTo` starts a cued video, which is right only once play has been asked for.
            run(state.isPlaying ? "ytp.seekTo(\(time),true)" : "ytp.cueVideoById({videoId:'\(cuedID)',startSeconds:\(time)})")
            return
        }
        state.currentTime = seconds
        pendingSeek = (seconds, Date().addingTimeInterval(3))
        run("ytp.seekTo(\(String(format: "%.3f", max(0, seconds))),true)")
    }

    func setVolume(_ volume: Double) {
        guard volume.isFinite else { return }
        state.volume = (min(max(volume, 0), 1) * 100).rounded() / 100
        if state.isLoading { carriedVolume = state.volume }
        run("ytp.setVolume(\(Int((state.volume * 100).rounded())))")
    }

    func setMuted(_ muted: Bool) {
        state.isMuted = muted
        run(muted ? "ytp.mute()" : "ytp.unMute()")
    }

    func smokeFacts() async -> (lines: [String], ok: Bool) {
        // The fact is posted from onReady, so it is normally here already.
        for _ in 0..<60 where iframeFact == nil { try? await Task.sleep(for: .milliseconds(50)) }
        guard let fact = iframeFact else { return (["embed facts missing"], false) }
        return (["embed controls=\(fact.controls) iframe=\(fact.iframe)"], fact.iframe && fact.controls == "0")
    }

    func tearDown() {
        wakeTask?.cancel()
        wakeTask = nil
        onEvent = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "player")
        webView.pauseAllMediaPlayback {}
        webView.stopLoading()
    }

    private func run(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any], let event = body["event"] as? String else { return }
        let data = body["data"] as? Int
        switch event {
        case "state":
            let code = data ?? -2
            if code == 1, cuedID != nil {
                cuedID = nil
                // A seek sent just before may not have landed yet.
                pendingSeek = (state.currentTime, Date().addingTimeInterval(3))
            }
            if cuedID == nil || code == 0 || code == 2 {
                state.isPlaying = code == 1 || code == 3
                state.isPaused = code == 0 || code == 2
            }
            state.isMuted = body["muted"] as? Bool ?? false
            // The last poll can be stale when WebKit throttles the page's timer, and the end rule reads the time.
            if (body["d"] as? Double ?? 0) > 0 { applyTime(body) }
            onEvent?(.state(Self.stateNames[code] ?? String(code)))
        case "error":
            let code = data ?? -1
            Log.event("error=\(code)")
            onEvent?(.failed(Self.message(forErrorCode: code)))
        case "ready":
            state.isLoading = false
            let reported = (body["v"] as? Double).flatMap { $0.isFinite ? min(max($0, 0), 100) : nil } ?? 100
            // A level set while loading never reached the page.
            if let carriedVolume { setVolume(carriedVolume) } else { state.volume = reported / 100 }
            // Nor did a mute or a press on a cued video, and no state event would correct the icons.
            if cuedID != nil {
                setMuted(state.isMuted)
                if state.isPlaying { play() }
            }
            wakeTask?.cancel()
            wakeTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled, let self else { return }
                    run("tick()")
                }
            }
            onEvent?(.ready)
        case "time":
            applyTime(body)
        case "fact":
            iframeFact = (body["iframe"] as? Bool ?? false, body["controls"] as? String ?? "")
        case "apiLoadError", "jsError":
            let text = (body["data"] as? String ?? "").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            Log.event("event=\(event) data=\(text.prefix(200))")
        default:
            break
        }
    }

    private func applyTime(_ body: [String: Any]) {
        if cuedID != nil {
            // The page reports 0 for a moment after each re-cue.
            if let duration = body["d"] as? Double, duration > 0 { state.duration = duration }
            return
        }
        let time = body["t"] as? Double ?? 0
        if let pending = pendingSeek {
            guard abs(time - pending.target) <= 1.5 || Date() >= pending.deadline else { return }
            pendingSeek = nil
        }
        state.currentTime = time
        state.duration = body["d"] as? Double ?? 0
    }

    private static func message(forErrorCode code: Int) -> String {
        switch code {
        case 2, 100, 101, 150, 152: "This video can't be played here (not found, or embedding is disabled)."
        default: "Player error \(code)."
        }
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

    /// No player parameter removes the bottom row ("More videos", its shelf, the "Watch on YouTube" logo, share) or the title bar (title, channel, avatar); YouTube's current selectors in a client-world user script do.
    private static let hideEmbedChrome = """
    if(location.hostname==='www.youtube.com'&&location.pathname.startsWith('/embed/'))
      document.documentElement.appendChild(Object.assign(document.createElement('style'),{textContent:'.fullscreen-watch-next-entrypoint-wrapper,.watch-on-youtube-button-wrapper,.ytFullscreenVideoRecommendationsHost,.action-menu-engagement-buttons-wrapper,.ytmVideoInfoHost{display:none!important}'}))
    """

    private static func html(for start: PlayerStart, origin: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}#p{position:absolute;inset:0;background:#000}</style>
        </head><body><div id="p"></div>
        <script>
        var ytp;
        function post(o){window.webkit.messageHandlers.player.postMessage(o)}
        window.onerror=function(m){post({event:"jsError",data:String(m)})};
        function tick(){post({event:"time",t:Number(ytp.getCurrentTime())||0,d:Number(ytp.getDuration())||0})}
        function onYouTubeIframeAPIReady(){
          ytp=new YT.Player('p',{width:'100%',height:'100%',videoId:'\(start.request.id)',
            playerVars:{autoplay:\(start.paused ? 0 : 1),playsinline:1,controls:0,rel:0,iv_load_policy:3,fs:0,disablekb:1,\(start.muted ? "mute:1," : "")start:\(Int(max(start.position, 0))),origin:'\(origin)',widget_referrer:'\(origin)'},
            events:{
              onReady:function(e){
                \(start.volume.map { "e.target.setVolume(\(Int(($0 * 100).rounded())));" } ?? "")
                post({event:"ready",v:Number(e.target.getVolume())||0});
                var f=document.querySelector('iframe'),m=f&&/[?&]controls=([^&]*)/.exec(f.src);
                post({event:"fact",iframe:!!f,controls:m?m[1]:""});
                \(start.muted ? "e.target.mute();" : "")\(start.paused ? "" : "e.target.playVideo();")
                setInterval(tick,250)},
              onStateChange:function(e){post({event:"state",data:e.data,muted:e.target.isMuted(),t:Number(e.target.getCurrentTime())||0,d:Number(e.target.getDuration())||0})},
              onError:function(e){post({event:"error",data:e.data})}}})}
        </script>
        <script src="https://www.youtube.com/iframe_api" onerror="post({event:'apiLoadError'})"></script>
        </body></html>
        """
    }
}
