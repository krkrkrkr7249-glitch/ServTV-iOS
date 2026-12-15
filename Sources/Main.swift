import UIKit
import WebKit
import MobileVLCKit

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        let win = UIWindow(frame: UIScreen.main.bounds)
        win.backgroundColor = UIColor(red: 4/255, green: 9/255, blue: 7/255, alpha: 1)
        win.rootViewController = MainViewController()
        win.makeKeyAndVisible()
        self.window = win
        return true
    }
}

class MainViewController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    private var webView: WKWebView!
    private let appURL = URL(string: "https://krkrkrkr7249-glitch.github.io/My-movies-api/")!

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 4/255, green: 9/255, blue: 7/255, alpha: 1)

        let contentController = WKUserContentController()
        contentController.add(self, name: "nativePlayer")

        // ربط زر التشغيل في الواجهة تلقائياً بمشغل VLC المدمج داخل التطبيق
        let bridgeJS = """
        (function() {
            function hookPlayer() {
                if (typeof window.startFullscreenPlayer === 'function' && !window.startFullscreenPlayer._hooked) {
                    const orig = window.startFullscreenPlayer;
                    window.startFullscreenPlayer = function(item) {
                        if (item && (item.raw_url || item.stream_url) && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.nativePlayer) {
                            if (typeof window.addToHistory === 'function') window.addToHistory(item);
                            window.webkit.messageHandlers.nativePlayer.postMessage({
                                url: item.raw_url || item.stream_url,
                                title: item.title || 'ServTV'
                            });
                            return;
                        }
                        orig(item);
                    };
                    window.startFullscreenPlayer._hooked = true;
                }
            }
            hookPlayer();
            setInterval(hookPlayer, 1000);
        })();
        """
        let userScript = WKUserScript(source: bridgeJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        contentController.addUserScript(userScript)

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        webView = WKWebView(frame: view.bounds, configuration: config)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.backgroundColor = UIColor(red: 4/255, green: 9/255, blue: 7/255, alpha: 1)
        webView.isOpaque = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.navigationDelegate = self
        webView.uiDelegate = self
        view.addSubview(webView)

        webView.load(URLRequest(url: appURL))
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "nativePlayer",
              let body = message.body as? [String: Any],
              let urlStr = body["url"] as? String,
              let streamURL = URL(string: urlStr) else { return }

        let title = (body["title"] as? String) ?? "ServTV"
        let playerVC = VLCPlayerViewController(streamURL: streamURL, title: title)
        playerVC.modalPresentationStyle = .fullScreen
        present(playerVC, animated: true)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url {
            let host = url.host ?? ""
            if host.contains("wa.me") || host.contains("whatsapp") || host.contains("t.me") || (url.scheme != "http" && url.scheme != "https") {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            UIApplication.shared.open(url)
        }
        return nil
    }
}

class VLCPlayerViewController: UIViewController, VLCMediaPlayerDelegate {
    private let streamURL: URL
    private let mediaTitle: String
    private let mediaPlayer = VLCMediaPlayer()

    private let videoView = UIView()
    private let hudView = UIView()
    private let titleLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let playPauseBtn = UIButton(type: .system)
    private let seekSlider = UISlider()
    private let curTimeLabel = UILabel()
    private let durTimeLabel = UILabel()

    private var isSeeking = false
    private var isFillMode = false
    private var hideTimer: Timer?

    init(streamURL: URL, title: String) {
        self.streamURL = streamURL
        self.mediaTitle = title
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { return true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupUI()
        startPlayback()
    }

    private func setupUI() {
        videoView.backgroundColor = .black
        videoView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(videoView)

        hudView.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        hudView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hudView)

        NSLayoutConstraint.activate([
            videoView.topAnchor.constraint(equalTo: view.topAnchor),
            videoView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            videoView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            videoView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            hudView.topAnchor.constraint(equalTo: view.topAnchor),
            hudView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hudView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hudView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        let tapVideo = UITapGestureRecognizer(target: self, action: #selector(toggleHUD))
        videoView.addGestureRecognizer(tapVideo)

        let tapHud = UITapGestureRecognizer(target: self, action: #selector(toggleHUD))
        tapHud.cancelsTouchesInView = false
        hudView.addGestureRecognizer(tapHud)

        // زر الإغلاق
        let closeBtn = UIButton(type: .system)
        closeBtn.setTitle("✕ إغلاق", for: .normal)
        closeBtn.titleLabel?.font = .boldSystemFont(ofSize: 14)
        closeBtn.tintColor = .white
        closeBtn.backgroundColor = UIColor(red: 6/255, green: 78/255, blue: 59/255, alpha: 0.9)
        closeBtn.layer.cornerRadius = 16
        closeBtn.contentEdgeInsets = UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
        closeBtn.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false

        // زر ملء الشاشة
        let fillBtn = UIButton(type: .system)
        fillBtn.setTitle("ملء الشاشة", for: .normal)
        fillBtn.titleLabel?.font = .boldSystemFont(ofSize: 13)
        fillBtn.tintColor = .white
        fillBtn.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        fillBtn.layer.cornerRadius = 16
        fillBtn.contentEdgeInsets = UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
        fillBtn.addTarget(self, action: #selector(toggleFill), for: .touchUpInside)
        fillBtn.translatesAutoresizingMaskIntoConstraints = false

        // عنوان العمل
        titleLabel.text = mediaTitle
        titleLabel.textColor = .white
        titleLabel.font = .boldSystemFont(ofSize: 16)
        titleLabel.textAlignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        // أزرار التحكم بالمنتصف
        let backBtn = makeCircleButton(title: "-15s", action: #selector(rewind15))
        let fwdBtn = makeCircleButton(title: "+15s", action: #selector(forward15))

        playPauseBtn.setTitle("⏸", for: .normal)
        playPauseBtn.titleLabel?.font = .boldSystemFont(ofSize: 22)
        playPauseBtn.tintColor = .white
        playPauseBtn.backgroundColor = UIColor(red: 5/255, green: 150/255, blue: 105/255, alpha: 0.92)
        playPauseBtn.layer.cornerRadius = 30
        playPauseBtn.translatesAutoresizingMaskIntoConstraints = false
        playPauseBtn.widthAnchor.constraint(equalToConstant: 60).isActive = true
        playPauseBtn.heightAnchor.constraint(equalToConstant: 60).isActive = true
        playPauseBtn.addTarget(self, action: #selector(togglePlayPause), for: .touchUpInside)

        let centerStack = UIStackView(arrangedSubviews: [backBtn, playPauseBtn, fwdBtn])
        centerStack.axis = .horizontal
        centerStack.spacing = 28
        centerStack.alignment = .center
        centerStack.translatesAutoresizingMaskIntoConstraints = false

        spinner.color = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 1)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimating()

        // شريط التقديم والوقت
        curTimeLabel.text = "00:00"
        curTimeLabel.textColor = .white
        curTimeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)

        durTimeLabel.text = "LIVE"
        durTimeLabel.textColor = .lightGray
        durTimeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)

        seekSlider.minimumTrackTintColor = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 1)
        seekSlider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.3)
        seekSlider.addTarget(self, action: #selector(sliderBegan), for: .touchDown)
        seekSlider.addTarget(self, action: #selector(sliderEnded), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        let bottomStack = UIStackView(arrangedSubviews: [curTimeLabel, seekSlider, durTimeLabel])
        bottomStack.axis = .horizontal
        bottomStack.spacing = 10
        bottomStack.alignment = .center
        bottomStack.semanticContentAttribute = .forceLeftToRight
        bottomStack.translatesAutoresizingMaskIntoConstraints = false

        hudView.addSubview(closeBtn)
        hudView.addSubview(fillBtn)
        hudView.addSubview(titleLabel)
        hudView.addSubview(centerStack)
        hudView.addSubview(bottomStack)
        view.addSubview(spinner)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            closeBtn.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            closeBtn.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),

            fillBtn.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            fillBtn.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),

            titleLabel.centerYAnchor.constraint(equalTo: closeBtn.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: fillBtn.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: closeBtn.leadingAnchor, constant: -10),

            centerStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            centerStack.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            bottomStack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 18),
            bottomStack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -18),
            bottomStack.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -14)
        ])
    }

    private func makeCircleButton(title: String, action: Selector) -> UIButton {
        let btn = UIButton(type: .system)
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = .boldSystemFont(ofSize: 13)
        btn.tintColor = .white
        btn.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        btn.layer.borderColor = UIColor.white.withAlphaComponent(0.25).cgColor
        btn.layer.borderWidth = 1
        btn.layer.cornerRadius = 24
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: 48).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 48).isActive = true
        btn.addTarget(self, action: action, for: .touchUpInside)
        return btn
    }

    private func startPlayback() {
        mediaPlayer.drawable = videoView
        mediaPlayer.delegate = self
        let media = VLCMedia(url: streamURL)
        media.addOption(":network-caching=1500")
        mediaPlayer.media = media
        mediaPlayer.play()
        scheduleHideHUD()
    }

    @objc private func toggleHUD() {
        hudView.isHidden.toggle()
        if !hudView.isHidden { scheduleHideHUD() }
    }

    private func scheduleHideHUD() {
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
            self?.hudView.isHidden = true
        }
    }

    @objc private func togglePlayPause() {
        if mediaPlayer.isPlaying {
            mediaPlayer.pause()
            playPauseBtn.setTitle("▶", for: .normal)
        } else {
            mediaPlayer.play()
            playPauseBtn.setTitle("⏸", for: .normal)
        }
        scheduleHideHUD()
    }

    @objc private func rewind15() {
        mediaPlayer.jumpBackward(15)
        scheduleHideHUD()
    }

    @objc private func forward15() {
        mediaPlayer.jumpForward(15)
        scheduleHideHUD()
    }

    @objc private func toggleFill() {
        isFillMode.toggle()
        if isFillMode {
            let size = UIScreen.main.bounds.size
            let ratio = "\(Int(max(size.width, size.height))):\(Int(min(size.width, size.height)))"
            mediaPlayer.videoAspectRatio = strdup(ratio)
        } else {
            mediaPlayer.videoAspectRatio = nil
        }
        scheduleHideHUD()
    }

    @objc private func sliderBegan() {
        isSeeking = true
        hideTimer?.invalidate()
    }

    @objc private func sliderEnded() {
        mediaPlayer.position = seekSlider.value
        isSeeking = false
        scheduleHideHUD()
    }

    @objc private func closeTapped() {
        hideTimer?.invalidate()
        mediaPlayer.stop()
        mediaPlayer.drawable = nil
        dismiss(animated: true)
    }

    func mediaPlayerStateChanged(_ aNotification: Notification) {
        DispatchQueue.main.async {
            switch self.mediaPlayer.state {
            case .playing:
                self.spinner.stopAnimating()
                self.playPauseBtn.setTitle("⏸", for: .normal)
            case .paused:
                self.spinner.stopAnimating()
                self.playPauseBtn.setTitle("▶", for: .normal)
            case .buffering, .opening:
                self.spinner.startAnimating()
            case .error:
                self.spinner.stopAnimating()
                let alert = UIAlertController(title: "تعذر التشغيل", message: "تأكد من صلاحية الاشتراك أو اتصال الإنترنت", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "إغلاق", style: .default) { _ in self.closeTapped() })
                self.present(alert, animated: true)
            default:
                break
            }
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        DispatchQueue.main.async {
            self.spinner.stopAnimating()
            if !self.isSeeking {
                self.seekSlider.value = self.mediaPlayer.position
            }
            let curMs = Int(self.mediaPlayer.time.intValue)
            self.curTimeLabel.text = self.formatMs(curMs)
            if let rem = self.mediaPlayer.remainingTime {
                let totalMs = curMs + abs(Int(rem.intValue))
                if totalMs > 0 {
                    self.durTimeLabel.text = self.formatMs(totalMs)
                }
            }
        }
    }

    private func formatMs(_ ms: Int) -> String {
        let totalSec = max(0, ms / 1000)
        let h = totalSec / 3600
        let m = (totalSec % 3600) / 60
        let s = totalSec % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}
