import AVFAudio
import SwiftUI
import WebKit

struct YouTubePlayerView: UIViewRepresentable {
    let videoId: String
    let start: Int
    let speed: Double
    let playRequest: UUID
    let onEnd: () -> Void
    let onProgress: (Int, Int) -> Void
    let onError: () -> Void

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var current: YouTubePlayerView?
        private var ready = false
        private var retry: Task<Void, Never>?

        func reset() {
            retry?.cancel()
            ready = false
        }

        func play(in view: WKWebView) {
            guard ready else { return }
            retry?.cancel()
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .moviePlayback)
            } catch {
                print("Unable to activate playback audio session: \(error)")
            }
            view.evaluateJavaScript("window.player?.playVideo?.()")
            // A newly cued iframe can ignore the first command. Never resume a paused video.
            retry = Task { @MainActor [weak view] in
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                _ = try? await view?.evaluateJavaScript("""
                    if ([-1, 5].includes(window.player?.getPlayerState?.())) {
                        window.player.playVideo();
                    }
                    """)
            }
        }

        var lastTick = Date.distantPast

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let current,
                  let data = message.body as? [String: Any],
                  data["id"] as? String == current.videoId else { return }
            if data["event"] as? String == "ready", let view = message.webView {
                ready = true
                play(in: view)
                return
            }
            guard let position = data["position"] as? Int else { return }
            retry?.cancel()
            if position == -2 { current.onEnd(); return }
            if position < 0 { current.onError(); return }
            let now = Date()
            let elapsed = data["playing"] as? Bool == true && now.timeIntervalSince(lastTick) >= 0.8 ? 1 : 0
            if elapsed > 0 { lastTick = now }
            current.onProgress(position, elapsed)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = false
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(context.coordinator, name: "progress")
        let view = WKWebView(frame: .zero, configuration: config)
        view.scrollView.isScrollEnabled = false
        return view
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.reset()
        coordinator.current = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "progress")
        view.pauseAllMediaPlayback()
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let previous = context.coordinator.current
        context.coordinator.current = self
        if previous?.videoId == videoId {
            if previous?.playRequest != playRequest {
                context.coordinator.play(in: webView)
            }
            if previous?.speed != speed {
                webView.evaluateJavaScript("window.player?.setPlaybackRate(\(speed))")
            }
            return
        }
        context.coordinator.reset()
        guard videoId.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil else { return }
        let html = """
        <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>html,body,#player{width:100%;height:100%;margin:0;background:black;border:0}</style>
        <iframe id="player" allow="autoplay; encrypted-media; fullscreen" allowfullscreen
            src="https://www.youtube-nocookie.com/embed/\(videoId)?enablejsapi=1&amp;playsinline=1&amp;rel=0&amp;start=\(max(0, start))"></iframe>
        <script>
        const id = '\(videoId)';
        function report(position, playing=false) {
            window.webkit.messageHandlers.progress.postMessage({id, position, playing});
        }
        function onYouTubeIframeAPIReady() {
            const player = window.player = new YT.Player('player', {
                events: {
                    onError: () => report(-1),
                    onStateChange: e => {
                        const actual = player.getVideoData()?.video_id;
                        if (actual && actual !== id) {
                            player.stopVideo();
                            report(-1);
                            return;
                        }
                        if (e.data === 0) report(-2);
                        if (e.data === 2) report(Math.floor(player.getCurrentTime()));
                    },
                    onReady: event => {
                        window.webkit.messageHandlers.progress.postMessage({id, event: "ready"});
                        event.target.setPlaybackRate(\(speed));
                        setInterval(() => {
                            if (player.getPlayerState() === 1) report(Math.floor(player.getCurrentTime()), true);
                        }, 1000);
                    }
                }
            });
        }
        </script>
        <script src="https://www.youtube.com/iframe_api" onerror="report(-1)"></script>
        """
        let origin = Bundle.main.bundleIdentifier ?? "personal.tube"
        webView.loadHTMLString(html, baseURL: URL(string: "https://\(origin)/"))
    }
}
