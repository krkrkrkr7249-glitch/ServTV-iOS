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
            const origStart = window.startFullscreenPlayer;
            window.startFullscreenPlayer = function(rawItem) {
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
          }
          if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', attachNativeBridge);
          } else {
            attachNativeBridge();
          }
          setTimeout(attachNativeBridge, 1200);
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

// ================= 3. مشغّل MobileVLCKit المطوّر (القسم الرابع) =================
class VLCPlayerViewController: UIViewController, VLCMediaPlayerDelegate {
    private let itemTitle: String
    private let primaryURL: String
    private let altURL: String
    private let isLive: Bool

    var onProgressSync: ((String, Int) -> Void)?

    private let mediaPlayer = VLCMediaPlayer()
    private let videoView = UIView()
    private let hudView = UIView()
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
    private var isSeeking = false
    private var isAspectFill = true
    private var hasRestoredPosition = false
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

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupLayout()
        setupGestures()
        setupPlayer()
        startPlayback(urlString: primaryURL)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        savePlaybackProgress()
        hudTimer?.invalidate()
        mediaPlayer.stop()
    }

    // MARK: - إعداد الواجهة النظيفة (بدون زر القوائم)
    private func setupLayout() {
        videoView.frame = view.bounds
        videoView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        videoView.backgroundColor = .black
        view.addSubview(videoView)

        spinner.color = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 1)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimating()
        view.addSubview(spinner)

        hudView.frame = view.bounds
        hudView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        hudView.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        view.addSubview(hudView)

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

        statusLabel.text = isLive ? "● بث مباشر" : "ServTV Player"
        statusLabel.textColor = UIColor(red: 52/255, green: 211/255, blue: 153/255, alpha: 1)
        statusLabel.font = .boldSystemFont(ofSize: 11)
        statusLabel.textAlignment = .right

        let titleStack = UIStackView(arrangedSubviews: [titleLabel, statusLabel])
        titleStack.axis = .vertical
        titleStack.spacing = 2

        let airPlayView = AVRoutePickerView()
        airPlayView.tintColor = .white
        airPlayView.activeTintColor = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 1)
        airPlayView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            airPlayView.widthAnchor.constraint(equalToConstant: 32),
            airPlayView.heightAnchor.constraint(equalToConstant: 32)
        ])

        stylePillButton(aspectBtn, title: "ملء")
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

        resetHudAutoHide()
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
    }

    // MARK: - إيماءات اللمس (النقر المزدوج + التكبير بإصبعين)
    private func setupGestures() {
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(toggleHud))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        singleTap.require(toFail: doubleTap)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))

        view.addGestureRecognizer(singleTap)
        view.addGestureRecognizer(doubleTap)
        view.addGestureRecognizer(pinch)
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard !isLive else { return }
        let x = gesture.location(in: view).x
        if x < view.bounds.width / 2 {
            seekBack15()
        } else {
            seekFwd15()
        }
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .ended {
            isAspectFill = gesture.scale > 1.0
            applyAspectMode()
        }
    }

    // MARK: - تشغيل VLC والاستئناف الذكي
    private func setupPlayer() {
        mediaPlayer.drawable = videoView
        mediaPlayer.delegate = self
    }

    private func startPlayback(urlString: String) {
        guard let url = URL(string: urlString) else { return }
        spinner.startAnimating()
        let media = VLCMedia(url: url)
        media.addOptions([
            "network-caching": isLive ? 1500 : 2500,
            "live-caching": 1500
        ])
        mediaPlayer.media = media
        mediaPlayer.play()
        applyAspectMode()
    }

    private func applyAspectMode() {
        if isAspectFill {
            let w = Int(max(view.bounds.width, view.bounds.height))
            let h = Int(min(view.bounds.width, view.bounds.height))
            let ratio = "\(w):\(h)"
            ratio.withCString { mediaPlayer.videoAspectRatio = UnsafeMutablePointer(mutating: $0) }
            aspectBtn.setTitle("ملء ✓", for: .normal)
        } else {
            mediaPlayer.videoAspectRatio = nil
            aspectBtn.setTitle("أصلي", for: .normal)
        }
    }

    private var progressKey: String { "servtv_pos_\(itemTitle)" }

    private func restoreSavedPositionIfNeeded() {
        guard !isLive, !hasRestoredPosition else { return }
        let totalMs = mediaPlayer.media?.length.intValue ?? 0
        guard totalMs > 30_000 else { return }
        hasRestoredPosition = true
        let savedMs = UserDefaults.standard.integer(forKey: progressKey)
        if savedMs > 10_000 && savedMs < (totalMs - 15_000) {
            mediaPlayer.time = VLCTime(int: Int32(savedMs))
        }
    }

    private func savePlaybackProgress() {
        guard !isLive else { return }
        let curMs = Int(mediaPlayer.time.intValue)
        let totalMs = Int(mediaPlayer.media?.length.intValue ?? 0)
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
        switch mediaPlayer.state {
        case .playing:
            spinner.stopAnimating()
            reconnectAttempts = 0
            statusLabel.text = isLive ? "● بث مباشر" : "جاري التشغيل"
            updatePlayIcon(playing: true)
            restoreSavedPositionIfNeeded()
        case .buffering:
            spinner.startAnimating()
        case .paused:
            spinner.stopAnimating()
            updatePlayIcon(playing: false)
            savePlaybackProgress()
        case .error, .ended:
            spinner.stopAnimating()
            if isLive && reconnectAttempts < 3 {
                reconnectAttempts += 1
                statusLabel.text = "إعادة الاتصال (\(reconnectAttempts)/3)..."
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    guard let self = self else { return }
                    let target = (!self.usedAltURL && !self.altURL.isEmpty && self.reconnectAttempts == 2) ? self.altURL : self.primaryURL
                    if target == self.altURL { self.usedAltURL = true }
                    self.startPlayback(urlString: target)
                }
            } else if !isLive && mediaPlayer.state == .ended {
                onProgressSync?(itemTitle, 100)
                UserDefaults.standard.removeObject(forKey: progressKey)
            }
        default:
            break
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        guard !isLive, !isSeeking else { return }
        let cur = Int(mediaPlayer.time.intValue)
        let total = Int(mediaPlayer.media?.length.intValue ?? 0)
        currentTimeLabel.text = formatTime(ms: cur)
        if total > 0 {
            totalTimeLabel.text = formatTime(ms: total)
            seekSlider.value = Float(cur) / Float(total)
        }
    }

    private func formatTime(ms: Int) -> String {
        let secs = max(0, ms / 1000)
        let h = secs / 3600
        let m = (secs % 3600) / 60
        let s = secs % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    // MARK: - أزرار التحكم
    @objc private func toggleHud() {
        hudVisible.toggle()
        UIView.animate(withDuration: 0.22) {
            self.hudView.alpha = self.hudVisible ? 1 : 0
        }
        if hudVisible { resetHudAutoHide() }
    }

    private func resetHudAutoHide() {
        hudTimer?.invalidate()
        hudTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: false) { [weak self] _ in
            guard let self = self, self.mediaPlayer.isPlaying else { return }
            self.hudVisible = false
            UIView.animate(withDuration: 0.25) { self.hudView.alpha = 0 }
        }
    }

    private func updatePlayIcon(playing: Bool) {
        let cfg = UIImage.SymbolConfiguration(pointSize: 38, weight: .bold)
        let name = playing ? "pause.circle.fill" : "play.circle.fill"
        playPauseBtn.setImage(UIImage(systemName: name, withConfiguration: cfg), for: .normal)
    }

    @objc private func togglePlayPause() {
        if mediaPlayer.isPlaying { mediaPlayer.pause() } else { mediaPlayer.play() }
        resetHudAutoHide()
    }

    @objc private func seekBack15() {
        mediaPlayer.jumpBackward(15)
        resetHudAutoHide()
    }

    @objc private func seekFwd15() {
        mediaPlayer.jumpForward(15)
        resetHudAutoHide()
    }

    @objc private func sliderTouchDown() { isSeeking = true }

    @objc private func sliderTouchUp() {
        isSeeking = false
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
        let sheet = UIAlertController(title: "الترجمة والصوت", message: nil, preferredStyle: .actionSheet)

        if let subNames = mediaPlayer.videoSubTitlesNames as? [String],
           let subIndexes = mediaPlayer.videoSubTitlesIndexes as? [NSNumber] {
            for (i, name) in subNames.enumerated() where i < subIndexes.count {
                let idx = subIndexes[i].int32Value
                let mark = (mediaPlayer.currentVideoSubTitleIndex == idx) ? " ✓" : ""
                sheet.addAction(UIAlertAction(title: "ترجمة: \(name)\(mark)", style: .default) { _ in
                    self.mediaPlayer.currentVideoSubTitleIndex = idx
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
                })
            }
        }

        sheet.addAction(UIAlertAction(title: "إلغاء", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = tracksBtn
            pop.sourceRect = tracksBtn.bounds
        }
        present(sheet, animated: true)
    }

    @objc private func closeTapped() {
        savePlaybackProgress()
        dismiss(animated: true)
    }
}
