import UIKit
import WebKit
import AVKit
import AVFoundation
import MobileVLCKit

// ================= 1. نقطة الدخول وإعداد التطبيق =================
@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
        try? AVAudioSession.sharedInstance().setActive(true)

        window = UIWindow(frame: UIScreen.main.bounds)
        window?.backgroundColor = UIColor(red: 3/255, green: 6/255, blue: 5/255, alpha: 1)
        window?.rootViewController = MainWebViewController()
        window?.makeKeyAndVisible()
        return true
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if let presented = window?.rootViewController?.presentedViewController, presented is VLCPlayerViewController {
            return .allButUpsideDown
        }
        return .portrait
    }
}

// ================= 2. شاشة الويب وجسر الربط مع index.html =================
class MainWebViewController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate {
    private var webView: WKWebView!
    private let appURL = "https://krkrkrkr7249-glitch.github.io/My-movies-api/"

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 3/255, green: 6/255, blue: 5/255, alpha: 1)
        setupWebView()
        loadApp()
    }

    private func setupWebView() {
        let contentController = WKUserContentController()
        contentController.add(self, name: "nativePlayer")

        // حقن جسر التشغيل الأصلي ليتولى MobileVLCKit التشغيل بدل مشغّل الويب
        let bridgeJS = """
        (function() {
          function attachNativeBridge() {
            if (window.startFullscreenPlayer && window.startFullscreenPlayer._servNativeBridge) return;
            const origStart = window.startFullscreenPlayer;
            const nativeStart = function(rawItem) {
              try {
                const item = (typeof hydrateItem === 'function') ? hydrateItem(rawItem) : rawItem;
                if (typeof addToHistory === 'function') addToHistory(item);
                const url = item?.raw_url || item?.stream_url || item?.alt_url || '';
                if (!url) {
                  if (typeof showToast === 'function') showToast('رابط البث غير متوفر');
                  return;
                }
                window.webkit.messageHandlers.nativePlayer.postMessage({
                  title: item?.title || 'ServTV',
                  url: url,
                  altUrl: item?.alt_url || item?.hls_url || '',
                  isLive: item?.type === 'بث مباشر'
                });
              } catch (e) {
                if (typeof origStart === 'function') origStart(rawItem);
              }
            };
            nativeStart._servNativeBridge = true;
            window.startFullscreenPlayer = nativeStart;
          }
          if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', attachNativeBridge);
          } else {
            attachNativeBridge();
          }
          setTimeout(attachNativeBridge, 1200);
          setTimeout(attachNativeBridge, 2500);
        })();
        """

        let script = WKUserScript(source: bridgeJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        contentController.addUserScript(script)

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        webView = WKWebView(frame: view.bounds, configuration: config)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 3/255, green: 6/255, blue: 5/255, alpha: 1)
        webView.scrollView.backgroundColor = UIColor(red: 3/255, green: 6/255, blue: 5/255, alpha: 1)
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.bounces = false
        view.addSubview(webView)
    }

    private func loadApp() {
        guard let url = URL(string: appURL) else { return }
        let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        webView.load(req)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "nativePlayer",
              presentedViewController == nil,
              let dict = message.body as? [String: Any],
              let urlStr = dict["url"] as? String else { return }

        let title = (dict["title"] as? String) ?? "ServTV"
        let altUrl = (dict["altUrl"] as? String) ?? ""
        let isLive = (dict["isLive"] as? Bool) ?? false

        let playerVC = VLCPlayerViewController(title: title, streamURL: urlStr, altURL: altUrl, isLive: isLive)
        playerVC.modalPresentationStyle = .fullScreen
        playerVC.onProgressSync = { [weak self] itemTitle, percent in
            let safeTitle = itemTitle
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
            let js = "if (typeof setServEpisodeProgress === 'function') { setServEpisodeProgress('\(safeTitle)', \(percent)); } if (typeof renderHome === 'function') { renderHome(); }"
            self?.webView.evaluateJavaScript(js, completionHandler: nil)
        }
        present(playerVC, animated: true)
    }
}

// ================= 3. مشغّل MobileVLCKit المحسّن (بدون تجميد أو حجب لمس) =================
class VLCPlayerViewController: UIViewController, VLCMediaPlayerDelegate {
    private let itemTitle: String
    private let primaryURL: String
    private let altURL: String
    private let isLive: Bool

    var onProgressSync: ((String, Int) -> Void)?

    private let mediaPlayer = VLCMediaPlayer()
    private let videoView = UIView()
    private let backdropTapButton = UIButton(type: .custom)
    private let hudView = UIView()
    private let hudDismissButton = UIButton(type: .custom)
    private let topBar = UIView()
    private let bottomBar = UIView()
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)

    private let playPauseBtn = UIButton(type: .system)
    private let back15Btn = UIButton(type: .system)
    private let fwd15Btn = UIButton(type: .system)
    private let speedBtn = UIButton(type: .system)
    private let tracksBtn = UIButton(type: .system)
    private let aspectBtn = UIButton(type: .system)
    private let closeBtn = UIButton(type: .system)

    private let seekSlider = UISlider()
    private let currentTimeLabel = UILabel()
    private let totalTimeLabel = UILabel()

    private var hudVisible = true
    private var hudTimer: Timer?
    private var stallWatchTimer: Timer?
    private var isSeeking = false
    private var isAspectFill = true
    private var hasRestoredPosition = false
    private var hasStartedPlaying = false
    private var hasCleanedUp = false

    // حالات مخزّنة محلياً لمنع استدعاء libvlc من المؤقتات على الخيط الرئيسي
    private var cachedIsPlaying = false
    private var cachedTimeMs: Int32 = 0
    private var cachedTotalMs: Int32 = 0
    private var lastTimeAdvanceDate = Date()
    private var lastLayoutSize: CGSize = .zero
    private var lastAppliedRatio: String?

    private var reconnectAttempts = 0
    private var usedAltURL = false
    private let speeds: [Float] = [1.0, 1.25, 1.5, 2.0]
    private var speedIdx = 0

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    init(title: String, streamURL: String, altURL: String, isLive: Bool) {
        self.itemTitle = title
        self.primaryURL = streamURL
        self.altURL = altURL
        self.isLive = isLive
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        cleanupPlayer()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupLayout()
        setupPinchGesture()
        setupPlayer()
        startStallWatchTimer()
        startPlayback(urlString: primaryURL)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        videoView.frame = view.bounds
        videoView.isUserInteractionEnabled = false
        backdropTapButton.frame = view.bounds
        hudView.frame = view.bounds
        hudDismissButton.frame = hudView.bounds

        if view.bounds.size != lastLayoutSize {
            lastLayoutSize = view.bounds.size
            if isAspectFill {
                applyAspectMode()
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed || isMovingFromParent {
            cleanupPlayer()
        }
    }

    private func cleanupPlayer() {
        guard !hasCleanedUp else { return }
        hasCleanedUp = true
        savePlaybackProgress()
        hudTimer?.invalidate()
        hudTimer = nil
        stallWatchTimer?.invalidate()
        stallWatchTimer = nil

        let player = mediaPlayer
        let drawableRef = videoView
        player.delegate = nil
        DispatchQueue.global(qos: .userInitiated).async {
            player.stop()
            DispatchQueue.main.async {
                _ = drawableRef
            }
        }
    }

    // MARK: - إعداد الواجهة مع زرّي لمس مباشرين بدل GestureRecognizer
    private func setupLayout() {
        // 1) طبقة الفيديو — معطّلة عن استقبال اللمس نهائياً
        videoView.frame = view.bounds
        videoView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        videoView.backgroundColor = .black
        videoView.isUserInteractionEnabled = false
        view.addSubview(videoView)

        // 2) زر شفاف بملء الشاشة فوق الفيديو مباشرة لإظهار الشريط فوراً بلمسة واحدة
        backdropTapButton.frame = view.bounds
        backdropTapButton.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backdropTapButton.backgroundColor = UIColor.black.withAlphaComponent(0.001)
        backdropTapButton.addTarget(self, action: #selector(toggleHud), for: .touchUpInside)
        view.addSubview(backdropTapButton)

        // 3) مؤشر التحميل — لا يحجب اللمس ويختفي عند التوقف
        spinner.color = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 1)
        spinner.hidesWhenStopped = true
        spinner.isUserInteractionEnabled = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimating()
        view.addSubview(spinner)

        // 4) طبقة أزرار التحكم HUD
        hudView.frame = view.bounds
        hudView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        hudView.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        view.addSubview(hudView)

        // زر خلفي داخل HUD لإخفائه عند لمس أي مساحة فارغة (خلف الأزرار)
        hudDismissButton.frame = hudView.bounds
        hudDismissButton.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        hudDismissButton.backgroundColor = UIColor.black.withAlphaComponent(0.001)
        hudDismissButton.addTarget(self, action: #selector(toggleHud), for: .touchUpInside)
        hudView.addSubview(hudDismissButton)

        // الشريط العلوي
        topBar.translatesAutoresizingMaskIntoConstraints = false
        hudView.addSubview(topBar)

        closeBtn.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        closeBtn.tintColor = .white
        closeBtn.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        titleLabel.text = itemTitle
        titleLabel.textColor = .white
        titleLabel.font = .boldSystemFont(ofSize: 15)
        titleLabel.textAlignment = .right
        titleLabel.lineBreakMode = .byTruncatingTail

        statusLabel.text = isLive ? "● بث مباشر" : "جاري تحميل البث..."
        statusLabel.textColor = UIColor(red: 52/255, green: 211/255, blue: 153/255, alpha: 1)
        statusLabel.font = .boldSystemFont(ofSize: 11)
        statusLabel.textAlignment = .right

        let titleStack = UIStackView(arrangedSubviews: [titleLabel, statusLabel])
        titleStack.axis = .vertical
        titleStack.spacing = 2
        titleStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let airPlayView = AVRoutePickerView()
        airPlayView.tintColor = .white
        airPlayView.activeTintColor = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 1)
        airPlayView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            airPlayView.widthAnchor.constraint(equalToConstant: 32),
            airPlayView.heightAnchor.constraint(equalToConstant: 32)
        ])

        stylePillButton(aspectBtn, title: "ملء ✓")
        aspectBtn.addTarget(self, action: #selector(toggleAspectFill), for: .touchUpInside)

        stylePillButton(tracksBtn, title: "الترجمة/الصوت")
        tracksBtn.addTarget(self, action: #selector(openTracksPicker), for: .touchUpInside)

        stylePillButton(speedBtn, title: "1x")
        speedBtn.isHidden = isLive
        speedBtn.addTarget(self, action: #selector(cycleSpeed), for: .touchUpInside)

        let leftControls = UIStackView(arrangedSubviews: [airPlayView, aspectBtn, tracksBtn, speedBtn])
        leftControls.axis = .horizontal
        leftControls.spacing = 8
        leftControls.alignment = .center
        leftControls.setContentHuggingPriority(.required, for: .horizontal)
        leftControls.setContentCompressionResistancePriority(.required, for: .horizontal)

        let topStack = UIStackView(arrangedSubviews: [leftControls, titleStack, closeBtn])
        topStack.axis = .horizontal
        topStack.spacing = 12
        topStack.alignment = .center
        topStack.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(topStack)

        // أزرار المنتصف
        let cfgLarge = UIImage.SymbolConfiguration(pointSize: 38, weight: .bold)
        let cfgMed = UIImage.SymbolConfiguration(pointSize: 26, weight: .semibold)

        playPauseBtn.setImage(UIImage(systemName: "pause.circle.fill", withConfiguration: cfgLarge), for: .normal)
        playPauseBtn.tintColor = .white
        playPauseBtn.addTarget(self, action: #selector(togglePlayPause), for: .touchUpInside)

        back15Btn.setImage(UIImage(systemName: "gobackward.15", withConfiguration: cfgMed), for: .normal)
        back15Btn.tintColor = .white
        back15Btn.isHidden = isLive
        back15Btn.addTarget(self, action: #selector(seekBack15), for: .touchUpInside)

        fwd15Btn.setImage(UIImage(systemName: "goforward.15", withConfiguration: cfgMed), for: .normal)
        fwd15Btn.tintColor = .white
        fwd15Btn.isHidden = isLive
        fwd15Btn.addTarget(self, action: #selector(seekFwd15), for: .touchUpInside)

        let centerStack = UIStackView(arrangedSubviews: [back15Btn, playPauseBtn, fwd15Btn])
        centerStack.axis = .horizontal
        centerStack.spacing = 42
        centerStack.alignment = .center
        centerStack.translatesAutoresizingMaskIntoConstraints = false
        hudView.addSubview(centerStack)

        // الشريط السفلي (التقدم والوقت)
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.isHidden = isLive
        hudView.addSubview(bottomBar)

        currentTimeLabel.text = "00:00"
        currentTimeLabel.textColor = .white
        currentTimeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)

        totalTimeLabel.text = "00:00"
        totalTimeLabel.textColor = UIColor.white.withAlphaComponent(0.8)
        totalTimeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)

        seekSlider.minimumTrackTintColor = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 1)
        seekSlider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.28)
        seekSlider.addTarget(self, action: #selector(sliderTouchDown), for: .touchDown)
        seekSlider.addTarget(self, action: #selector(sliderTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        let seekStack = UIStackView(arrangedSubviews: [currentTimeLabel, seekSlider, totalTimeLabel])
        seekStack.axis = .horizontal
        seekStack.spacing = 10
        seekStack.alignment = .center
        seekStack.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(seekStack)

        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            topBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            topBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),

            topStack.topAnchor.constraint(equalTo: topBar.topAnchor),
            topStack.bottomAnchor.constraint(equalTo: topBar.bottomAnchor),
            topStack.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            topStack.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),

            closeBtn.widthAnchor.constraint(equalToConstant: 36),
            closeBtn.heightAnchor.constraint(equalToConstant: 36),

            centerStack.centerXAnchor.constraint(equalTo: hudView.centerXAnchor),
            centerStack.centerYAnchor.constraint(equalTo: hudView.centerYAnchor),

            bottomBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -14),
            bottomBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 18),
            bottomBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -18),

            seekStack.topAnchor.constraint(equalTo: bottomBar.topAnchor),
            seekStack.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor),
            seekStack.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
            seekStack.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor)
        ])

        setHudVisible(true, animated: false)
    }

    private func stylePillButton(_ btn: UIButton, title: String) {
        btn.setTitle(title, for: .normal)
        btn.setTitleColor(.white, for: .normal)
        btn.titleLabel?.font = .boldSystemFont(ofSize: 11.5)
        btn.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        btn.layer.cornerRadius = 12
        btn.layer.borderWidth = 1
        btn.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        btn.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        btn.setContentHuggingPriority(.required, for: .horizontal)
        btn.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func setupPinchGesture() {
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.cancelsTouchesInView = false
        view.addGestureRecognizer(pinch)
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .ended {
            isAspectFill = gesture.scale > 1.0
            applyAspectMode()
        }
    }

    // MARK: - تشغيل VLC بدون استعلامات متزامنة تجمّد الواجهة
    private func setupPlayer() {
        mediaPlayer.drawable = videoView
        mediaPlayer.delegate = self
    }

    private func startStallWatchTimer() {
        stallWatchTimer?.invalidate()
        stallWatchTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in
            guard let self = self, !self.hasCleanedUp else { return }
            // لا نستدعي mediaPlayer هنا أبداً حتى لا يحدث قفل للخيط الرئيسي
            if self.videoView.isUserInteractionEnabled {
                self.videoView.isUserInteractionEnabled = false
            }
            guard self.hasStartedPlaying else { return }
            if !self.cachedIsPlaying {
                self.hideSpinner()
                return
            }
            if !self.isLive {
                let stalledFor = Date().timeIntervalSince(self.lastTimeAdvanceDate)
                if stalledFor > 3.0 {
                    self.showSpinner()
                } else {
                    self.hideSpinner()
                }
            } else {
                self.hideSpinner()
            }
        }
    }

    private func showSpinner() {
        if !spinner.isAnimating {
            spinner.startAnimating()
        }
    }

    private func hideSpinner() {
        if spinner.isAnimating {
            spinner.stopAnimating()
        }
    }

    private func startPlayback(urlString: String) {
        guard let url = URL(string: urlString) else { return }
        hasStartedPlaying = false
        cachedIsPlaying = false
        cachedTimeMs = 0
        cachedTotalMs = 0
        lastTimeAdvanceDate = Date()
        lastAppliedRatio = nil
        showSpinner()

        let media = VLCMedia(url: url)
        media.addOptions([
            "network-caching": isLive ? 1500 : 2500,
            "live-caching": 1500
        ])
        mediaPlayer.media = media
        mediaPlayer.play()
        videoView.isUserInteractionEnabled = false
        applyAspectMode()
    }

    private func switchToSource(urlString: String) {
        hasStartedPlaying = false
        cachedIsPlaying = false
        cachedTimeMs = 0
        cachedTotalMs = 0
        lastTimeAdvanceDate = Date()
        statusLabel.text = "جاري تبديل المصدر..."
        showSpinner()

        let player = mediaPlayer
        DispatchQueue.global(qos: .userInitiated).async {
            player.stop()
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.hasCleanedUp else { return }
                self.startPlayback(urlString: urlString)
            }
        }
    }

    private func applyAspectMode() {
        if isAspectFill {
            let w = Int(max(1, view.bounds.width))
            let h = Int(max(1, view.bounds.height))
            let ratio = "\(w):\(h)"
            if lastAppliedRatio != ratio {
                lastAppliedRatio = ratio
                ratio.withCString { mediaPlayer.videoAspectRatio = UnsafeMutablePointer(mutating: $0) }
            }
            if aspectBtn.title(for: .normal) != "ملء ✓" {
                aspectBtn.setTitle("ملء ✓", for: .normal)
            }
        } else {
            if lastAppliedRatio != nil {
                lastAppliedRatio = nil
                mediaPlayer.videoAspectRatio = nil
            }
            if aspectBtn.title(for: .normal) != "أصلي" {
                aspectBtn.setTitle("أصلي", for: .normal)
            }
        }
    }

    private var progressKey: String { "servtv_pos_\(itemTitle)" }

    private func restoreSavedPositionIfNeeded(totalMs: Int32) {
        guard !isLive, !hasRestoredPosition, totalMs > 30_000 else { return }
        hasRestoredPosition = true
        let savedMs = UserDefaults.standard.integer(forKey: progressKey)
        if savedMs > 10_000 && savedMs < Int(totalMs) - 15_000 {
            mediaPlayer.time = VLCTime(int: Int32(savedMs))
        }
    }

    private func savePlaybackProgress() {
        guard !isLive else { return }
        let curMs = Int(cachedTimeMs)
        let totalMs = Int(cachedTotalMs)
        guard totalMs > 30_000, curMs > 0 else { return }
        let pct = min(100, max(1, Int((Double(curMs) / Double(totalMs)) * 100.0)))
        if pct >= 95 {
            UserDefaults.standard.removeObject(forKey: progressKey)
        } else {
            UserDefaults.standard.set(curMs, forKey: progressKey)
        }
        onProgressSync?(itemTitle, pct)
    }

    // MARK: - أحداث VLCMediaPlayerDelegate
    func mediaPlayerStateChanged(_ aNotification: Notification) {
        guard !hasCleanedUp else { return }
        videoView.isUserInteractionEnabled = false

        switch mediaPlayer.state {
        case .playing:
            cachedIsPlaying = true
            hasStartedPlaying = true
            lastTimeAdvanceDate = Date()
            reconnectAttempts = 0
            hideSpinner()
            statusLabel.text = isLive ? "● بث مباشر" : "جاري التشغيل"
            updatePlayIcon(playing: true)
            let total = mediaPlayer.media?.length.intValue ?? 0
            if total > 0 {
                cachedTotalMs = total
                restoreSavedPositionIfNeeded(totalMs: total)
            }
            resetHudAutoHide()
        case .buffering:
            if !hasStartedPlaying {
                showSpinner()
            }
        case .paused:
            cachedIsPlaying = false
            hideSpinner()
            updatePlayIcon(playing: false)
            setHudVisible(true, animated: true)
            hudTimer?.invalidate()
            savePlaybackProgress()
        case .error, .ended:
            cachedIsPlaying = false
            hideSpinner()
            if isLive && reconnectAttempts < 3 {
                reconnectAttempts += 1
                statusLabel.text = "إعادة الاتصال (\(reconnectAttempts)/3)..."
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    guard let self = self, !self.hasCleanedUp else { return }
                    let target = (!self.usedAltURL && !self.altURL.isEmpty && self.reconnectAttempts == 2) ? self.altURL : self.primaryURL
                    if target == self.altURL { self.usedAltURL = true }
                    self.switchToSource(urlString: target)
                }
            } else if !isLive && mediaPlayer.state == .ended {
                onProgressSync?(itemTitle, 100)
                UserDefaults.standard.removeObject(forKey: progressKey)
                setHudVisible(true, animated: true)
            }
        default:
            break
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        guard !hasCleanedUp else { return }
        let curMs = mediaPlayer.time.intValue
        let totalMs = mediaPlayer.media?.length.intValue ?? 0

        if curMs > 0 {
            if curMs != cachedTimeMs {
                cachedTimeMs = curMs
                lastTimeAdvanceDate = Date()
            }
            cachedIsPlaying = true
            hasStartedPlaying = true
            hideSpinner()
            if statusLabel.text != (isLive ? "● بث مباشر" : "جاري التشغيل") {
                statusLabel.text = isLive ? "● بث مباشر" : "جاري التشغيل"
            }
            updatePlayIcon(playing: true)
        }

        if totalMs > 0 {
            cachedTotalMs = totalMs
            restoreSavedPositionIfNeeded(totalMs: totalMs)
        }

        guard !isLive, !isSeeking else { return }
        currentTimeLabel.text = formatTime(ms: Int(curMs))
        if cachedTotalMs > 0 {
            totalTimeLabel.text = formatTime(ms: Int(cachedTotalMs))
            seekSlider.value = Float(curMs) / Float(cachedTotalMs)
        }
    }

    private func formatTime(ms: Int) -> String {
        let secs = max(0, ms / 1000)
        let h = secs / 3600
        let m = (secs % 3600) / 60
        let s = secs % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    // MARK: - إظهار وإخفاء شريط التحكم والأزرار
    private func setHudVisible(_ visible: Bool, animated: Bool = true) {
        hudVisible = visible
        if visible {
            hudView.isHidden = false
            hudView.isUserInteractionEnabled = true
        } else {
            hudView.isUserInteractionEnabled = false
        }

        let applyAlpha = {
            self.hudView.alpha = visible ? 1 : 0
        }

        if animated {
            UIView.animate(
                withDuration: 0.2,
                delay: 0,
                options: [.allowUserInteraction, .beginFromCurrentState],
                animations: applyAlpha,
                completion: { _ in
                    if !self.hudVisible {
                        self.hudView.isHidden = true
                    }
                }
            )
        } else {
            applyAlpha()
            hudView.isHidden = !visible
        }

        if visible {
            resetHudAutoHide()
        } else {
            hudTimer?.invalidate()
        }
    }

    @objc private func toggleHud() {
        setHudVisible(!hudVisible, animated: true)
    }

    private func resetHudAutoHide() {
        hudTimer?.invalidate()
        hudTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: false) { [weak self] _ in
            guard let self = self, self.cachedIsPlaying, self.presentedViewController == nil else { return }
            self.setHudVisible(false, animated: true)
        }
    }

    private func updatePlayIcon(playing: Bool) {
        let cfg = UIImage.SymbolConfiguration(pointSize: 38, weight: .bold)
        let name = playing ? "pause.circle.fill" : "play.circle.fill"
        playPauseBtn.setImage(UIImage(systemName: name, withConfiguration: cfg), for: .normal)
    }

    @objc private func togglePlayPause() {
        if cachedIsPlaying {
            cachedIsPlaying = false
            updatePlayIcon(playing: false)
            hideSpinner()
            hudTimer?.invalidate()
            mediaPlayer.pause()
        } else {
            cachedIsPlaying = true
            lastTimeAdvanceDate = Date()
            updatePlayIcon(playing: true)
            mediaPlayer.play()
            resetHudAutoHide()
        }
    }

    @objc private func seekBack15() {
        lastTimeAdvanceDate = Date()
        mediaPlayer.jumpBackward(15)
        resetHudAutoHide()
    }

    @objc private func seekFwd15() {
        lastTimeAdvanceDate = Date()
        mediaPlayer.jumpForward(15)
        resetHudAutoHide()
    }

    @objc private func sliderTouchDown() {
        isSeeking = true
        hudTimer?.invalidate()
    }

    @objc private func sliderTouchUp() {
        isSeeking = false
        lastTimeAdvanceDate = Date()
        mediaPlayer.position = seekSlider.value
        resetHudAutoHide()
    }

    @objc private func toggleAspectFill() {
        isAspectFill.toggle()
        applyAspectMode()
        resetHudAutoHide()
    }

    @objc private func cycleSpeed() {
        speedIdx = (speedIdx + 1) % speeds.count
        let rate = speeds[speedIdx]
        mediaPlayer.rate = rate
        speedBtn.setTitle(rate == 1.0 ? "1x" : "\(rate)x", for: .normal)
        resetHudAutoHide()
    }

    @objc private func openTracksPicker() {
        hudTimer?.invalidate()
        let sheet = UIAlertController(title: "الترجمة والصوت والمصدر", message: nil, preferredStyle: .actionSheet)

        if let subNames = mediaPlayer.videoSubTitlesNames as? [String],
           let subIndexes = mediaPlayer.videoSubTitlesIndexes as? [NSNumber] {
            for (i, name) in subNames.enumerated() where i < subIndexes.count {
                let idx = subIndexes[i].int32Value
                let mark = (mediaPlayer.currentVideoSubTitleIndex == idx) ? " ✓" : ""
                sheet.addAction(UIAlertAction(title: "ترجمة: \(name)\(mark)", style: .default) { _ in
                    self.mediaPlayer.currentVideoSubTitleIndex = idx
                    self.resetHudAutoHide()
                })
            }
        }

        if let audioNames = mediaPlayer.audioTrackNames as? [String],
           let audioIndexes = mediaPlayer.audioTrackIndexes as? [NSNumber] {
            for (i, name) in audioNames.enumerated() where i < audioIndexes.count {
                let idx = audioIndexes[i].int32Value
                let mark = (mediaPlayer.currentAudioTrackIndex == idx) ? " ✓" : ""
                sheet.addAction(UIAlertAction(title: "صوت: \(name)\(mark)", style: .default) { _ in
                    self.mediaPlayer.currentAudioTrackIndex = idx
                    self.resetHudAutoHide()
                })
            }
        }

        if !altURL.isEmpty && altURL != primaryURL {
            let nextTitle = usedAltURL ? "التبديل للمصدر الرئيسي" : "التبديل للمصدر البديل (جودة/سيرفر آخر)"
            sheet.addAction(UIAlertAction(title: nextTitle, style: .default) { _ in
                self.usedAltURL.toggle()
                let target = self.usedAltURL ? self.altURL : self.primaryURL
                self.switchToSource(urlString: target)
                self.resetHudAutoHide()
            })
        }

        sheet.addAction(UIAlertAction(title: "إلغاء", style: .cancel) { _ in
            self.resetHudAutoHide()
        })

        if let pop = sheet.popoverPresentationController {
            pop.sourceView = tracksBtn
            pop.sourceRect = tracksBtn.bounds
        }
        present(sheet, animated: true)
    }

    @objc private func closeTapped() {
        cleanupPlayer()
        dismiss(animated: true)
    }
}
