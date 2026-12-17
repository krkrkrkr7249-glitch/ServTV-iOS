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

class VLCPlayerViewController: UIViewController, VLCMediaPlayerDelegate, UIGestureRecognizerDelegate {
    private let streamURL: URL
    private let mediaTitle: String
    private let mediaPlayer = VLCMediaPlayer()

    private let videoView = UIView()
    private let hudView = UIView()
    private let topGradient = CAGradientLayer()
    private let bottomGradient = CAGradientLayer()

    private let closeBtn = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let lockBtn = UIButton(type: .system)
    private let unlockOverlayBtn = UIButton(type: .system)

    private let spinner = UIActivityIndicatorView(style: .large)
    private let playPauseBtn = UIButton(type: .system)
    private let backBtn = UIButton(type: .system)
    private let fwdBtn = UIButton(type: .system)

    private let seekSlider = UISlider()
    private let curTimeLabel = UILabel()
    private let durTimeLabel = UILabel()

    private let speedBtn = UIButton(type: .system)
    private let qualityBtn = UIButton(type: .system)
    private let tracksBtn = UIButton(type: .system)
    private let aspectBtn = UIButton(type: .system)

    private let statusBadge = UILabel()

    private var isSeeking = false
    private var isLocked = false
    private var currentRate: Float = 1.0
    private var currentAspectMode = "ملء الشاشة"
    private var currentCachingMs = 1500
    private var detectedResolutionText = "تلقائي"
    private var hideTimer: Timer?
    private var badgeTimer: Timer?
    private var initialPanValue: Float = 0
    private var lastBoundsSize: CGSize = .zero

    init(streamURL: URL, title: String) {
        self.streamURL = streamURL
        self.mediaTitle = title
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { return true }
    override var prefersHomeIndicatorAutoHidden: Bool { return true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.clipsToBounds = true
        setupUI()
        setupDynamicMenus()
        setupGestures()
        startPlayback(cachingMs: currentCachingMs, seekToTime: nil)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        topGradient.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 110)
        bottomGradient.frame = CGRect(x: 0, y: view.bounds.height - 140, width: view.bounds.width, height: 140)
        if view.bounds.size != lastBoundsSize {
            lastBoundsSize = view.bounds.size
            applyCurrentAspectMode()
        }
    }

    private func setupUI() {
        videoView.backgroundColor = .black
        videoView.isUserInteractionEnabled = false
        videoView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(videoView)

        hudView.backgroundColor = UIColor.black.withAlphaComponent(0.24)
        hudView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hudView)

        topGradient.colors = [UIColor.black.withAlphaComponent(0.78).cgColor, UIColor.clear.cgColor]
        hudView.layer.addSublayer(topGradient)

        bottomGradient.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.86).cgColor]
        hudView.layer.addSublayer(bottomGradient)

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

        let xCfg = UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)
        closeBtn.setImage(UIImage(systemName: "xmark", withConfiguration: xCfg), for: .normal)
        closeBtn.tintColor = .white
        closeBtn.backgroundColor = UIColor(red: 6/255, green: 78/255, blue: 59/255, alpha: 0.92)
        closeBtn.layer.cornerRadius = 19
        closeBtn.layer.borderWidth = 1
        closeBtn.layer.borderColor = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 0.45).cgColor
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.widthAnchor.constraint(equalToConstant: 38).isActive = true
        closeBtn.heightAnchor.constraint(equalToConstant: 38).isActive = true
        closeBtn.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        titleLabel.text = mediaTitle
        titleLabel.textColor = .white
        titleLabel.font = .boldSystemFont(ofSize: 15)
        titleLabel.textAlignment = .right
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let lockCfg = UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)
        lockBtn.setImage(UIImage(systemName: "lock.open", withConfiguration: lockCfg), for: .normal)
        lockBtn.tintColor = .white
        lockBtn.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        lockBtn.layer.cornerRadius = 19
        lockBtn.translatesAutoresizingMaskIntoConstraints = false
        lockBtn.widthAnchor.constraint(equalToConstant: 38).isActive = true
        lockBtn.heightAnchor.constraint(equalToConstant: 38).isActive = true
        lockBtn.addTarget(self, action: #selector(toggleLock), for: .touchUpInside)

        unlockOverlayBtn.setImage(UIImage(systemName: "lock.fill", withConfiguration: lockCfg), for: .normal)
        unlockOverlayBtn.setTitle("  فتح القفل", for: .normal)
        unlockOverlayBtn.titleLabel?.font = .boldSystemFont(ofSize: 13)
        unlockOverlayBtn.tintColor = .white
        unlockOverlayBtn.backgroundColor = UIColor(red: 6/255, green: 78/255, blue: 59/255, alpha: 0.92)
        unlockOverlayBtn.layer.cornerRadius = 18
        unlockOverlayBtn.contentEdgeInsets = UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
        unlockOverlayBtn.isHidden = true
        unlockOverlayBtn.translatesAutoresizingMaskIntoConstraints = false
        unlockOverlayBtn.addTarget(self, action: #selector(toggleLock), for: .touchUpInside)

        statusBadge.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        statusBadge.textColor = .white
        statusBadge.font = .boldSystemFont(ofSize: 13)
        statusBadge.textAlignment = .center
        statusBadge.layer.cornerRadius = 15
        statusBadge.layer.masksToBounds = true
        statusBadge.layer.borderWidth = 1
        statusBadge.layer.borderColor = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 0.5).cgColor
        statusBadge.isHidden = true
        statusBadge.translatesAutoresizingMaskIntoConstraints = false

        configureCenterSkipButton(backBtn, systemName: "gobackward.15", action: #selector(rewind15))
        configureCenterSkipButton(fwdBtn, systemName: "goforward.15", action: #selector(forward15))

        let playCfg = UIImage.SymbolConfiguration(pointSize: 24, weight: .bold)
        playPauseBtn.setImage(UIImage(systemName: "pause.fill", withConfiguration: playCfg), for: .normal)
        playPauseBtn.tintColor = .white
        playPauseBtn.backgroundColor = UIColor(red: 5/255, green: 150/255, blue: 105/255, alpha: 0.95)
        playPauseBtn.layer.cornerRadius = 31
        playPauseBtn.translatesAutoresizingMaskIntoConstraints = false
        playPauseBtn.widthAnchor.constraint(equalToConstant: 62).isActive = true
        playPauseBtn.heightAnchor.constraint(equalToConstant: 62).isActive = true
        playPauseBtn.addTarget(self, action: #selector(togglePlayPause), for: .touchUpInside)

        let centerStack = UIStackView(arrangedSubviews: [backBtn, playPauseBtn, fwdBtn])
        centerStack.axis = .horizontal
        centerStack.spacing = 32
        centerStack.alignment = .center
        centerStack.semanticContentAttribute = .forceLeftToRight
        centerStack.translatesAutoresizingMaskIntoConstraints = false

        spinner.color = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 1)
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimating()

        curTimeLabel.text = "00:00"
        curTimeLabel.textColor = .white
        curTimeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)

        durTimeLabel.text = "LIVE"
        durTimeLabel.textColor = .lightGray
        durTimeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)

        seekSlider.minimumTrackTintColor = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 1)
        seekSlider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.28)
        seekSlider.addTarget(self, action: #selector(sliderBegan), for: .touchDown)
        seekSlider.addTarget(self, action: #selector(sliderEnded), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        let sliderStack = UIStackView(arrangedSubviews: [curTimeLabel, seekSlider, durTimeLabel])
        sliderStack.axis = .horizontal
        sliderStack.spacing = 10
        sliderStack.alignment = .center
        sliderStack.semanticContentAttribute = .forceLeftToRight
        sliderStack.translatesAutoresizingMaskIntoConstraints = false

        styleMenuPill(speedBtn, title: "1.0x", systemName: "speedometer")
        styleMenuPill(qualityBtn, title: "الجودة", systemName: "slider.horizontal.3")
        styleMenuPill(tracksBtn, title: "الصوت والترجمة", systemName: "captions.bubble")
        styleMenuPill(aspectBtn, title: "ملء الشاشة", systemName: "aspectratio")

        let menuStack = UIStackView(arrangedSubviews: [speedBtn, qualityBtn, tracksBtn, aspectBtn])
        menuStack.axis = .horizontal
        menuStack.spacing = 8
        menuStack.distribution = .fillProportionally
        menuStack.alignment = .center
        menuStack.translatesAutoresizingMaskIntoConstraints = false

        hudView.addSubview(closeBtn)
        hudView.addSubview(lockBtn)
        hudView.addSubview(titleLabel)
        hudView.addSubview(centerStack)
        hudView.addSubview(sliderStack)
        hudView.addSubview(menuStack)

        view.addSubview(spinner)
        view.addSubview(unlockOverlayBtn)
        view.addSubview(statusBadge)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            closeBtn.topAnchor.constraint(equalTo: safe.topAnchor, constant: 10),
            closeBtn.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),

            lockBtn.topAnchor.constraint(equalTo: safe.topAnchor, constant: 10),
            lockBtn.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),

            titleLabel.centerYAnchor.constraint(equalTo: closeBtn.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: closeBtn.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: lockBtn.leadingAnchor, constant: -12),

            unlockOverlayBtn.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            unlockOverlayBtn.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),

            statusBadge.topAnchor.constraint(equalTo: safe.topAnchor, constant: 56),
            statusBadge.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusBadge.heightAnchor.constraint(equalToConstant: 32),
            statusBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 130),

            centerStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            centerStack.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -6),

            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -6),

            menuStack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 14),
            menuStack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -14),
            menuStack.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -10),
            menuStack.heightAnchor.constraint(equalToConstant: 36),

            sliderStack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            sliderStack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            sliderStack.bottomAnchor.constraint(equalTo: menuStack.topAnchor, constant: -10)
        ])
    }

    private func configureCenterSkipButton(_ btn: UIButton, systemName: String, action: Selector) {
        let cfg = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        btn.setImage(UIImage(systemName: systemName, withConfiguration: cfg), for: .normal)
        btn.tintColor = .white
        btn.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        btn.layer.borderColor = UIColor.white.withAlphaComponent(0.25).cgColor
        btn.layer.borderWidth = 1
        btn.layer.cornerRadius = 25
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: 50).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 50).isActive = true
        btn.addTarget(self, action: action, for: .touchUpInside)
    }

    private func styleMenuPill(_ btn: UIButton, title: String, systemName: String) {
        let cfg = UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
        btn.setImage(UIImage(systemName: systemName, withConfiguration: cfg), for: .normal)
        btn.setTitle(" \(title)", for: .normal)
        btn.titleLabel?.font = .boldSystemFont(ofSize: 12)
        btn.titleLabel?.lineBreakMode = .byTruncatingTail
        btn.tintColor = .white
        btn.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        btn.layer.cornerRadius = 18
        btn.layer.borderWidth = 1
        btn.layer.borderColor = UIColor.white.withAlphaComponent(0.2).cgColor
        btn.contentEdgeInsets = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        btn.showsMenuAsPrimaryAction = true
    }

    // إظهار أو إخفاء القوائم بلمسة واحدة في أي مكان دون أي زر عائم مزعج
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        guard let touch = touches.first else { return }
        var v: UIView? = touch.view
        while let cur = v {
            if cur is UIControl { return }
            v = cur.superview
        }
        if isLocked {
            unlockOverlayBtn.isHidden.toggle()
            return
        }
        setHUDHidden(!hudView.isHidden)
    }

    private func setHUDHidden(_ hidden: Bool) {
        hudView.isHidden = hidden
        if !hidden {
            scheduleHideHUD()
        } else {
            hideTimer?.invalidate()
        }
    }

    private func setupGestures() {
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        doubleTap.delegate = self

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.45
        longPress.delegate = self

        let panGesture = UIPanGestureRecognizer(target: self, action: #selector(handleVerticalPan(_:)))
        panGesture.delegate = self

        let pinchGesture = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinchGesture.cancelsTouchesInView = true
        pinchGesture.delegate = self

        view.addGestureRecognizer(doubleTap)
        view.addGestureRecognizer(longPress)
        view.addGestureRecognizer(panGesture)
        view.addGestureRecognizer(pinchGesture)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var current: UIView? = touch.view
        while let v = current {
            if v is UIControl { return false }
            current = v.superview
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let pan = gestureRecognizer as? UIPanGestureRecognizer {
            let vel = pan.velocity(in: view)
            return abs(vel.y) > abs(vel.x) * 1.25
        }
        return true
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard !isLocked, gesture.state == .ended else { return }
        if gesture.scale > 1.12 {
            if currentAspectMode == "ملاءمة الشاشة" {
                currentAspectMode = "ملء الشاشة"
            } else {
                currentAspectMode = "تكبير سينمائي"
            }
            applyCurrentAspectMode()
            showBadge("الأبعاد: \(currentAspectMode)")
        } else if gesture.scale < 0.88 {
            if currentAspectMode == "تكبير سينمائي" {
                currentAspectMode = "ملء الشاشة"
            } else {
                currentAspectMode = "ملاءمة الشاشة"
            }
            applyCurrentAspectMode()
            showBadge("الأبعاد: \(currentAspectMode)")
        }
    }

    private func applyCurrentAspectMode() {
        let w = Int(max(view.bounds.width, view.bounds.height))
        let h = Int(min(view.bounds.width, view.bounds.height))
        let screenRatio = (w > 0 && h > 0) ? "\(w):\(h)" : "195:90"

        mediaPlayer.videoAspectRatio = nil

        switch currentAspectMode {
        case "ملء الشاشة":
            mediaPlayer.videoCropGeometry = strdup(screenRatio)
            UIView.animate(withDuration: 0.2) {
                self.videoView.transform = .identity
            }
            aspectBtn.setTitle(" ملء الشاشة", for: .normal)
        case "تكبير سينمائي":
            mediaPlayer.videoCropGeometry = strdup(screenRatio)
            UIView.animate(withDuration: 0.2) {
                self.videoView.transform = CGAffineTransform(scaleX: 1.26, y: 1.26)
            }
            aspectBtn.setTitle(" تكبير Zoom", for: .normal)
        case "16:9 عريض":
            mediaPlayer.videoCropGeometry = strdup("16:9")
            UIView.animate(withDuration: 0.2) {
                self.videoView.transform = .identity
            }
            aspectBtn.setTitle(" 16:9", for: .normal)
        case "21:9 سينمائي":
            mediaPlayer.videoCropGeometry = strdup("21:9")
            UIView.animate(withDuration: 0.2) {
                self.videoView.transform = .identity
            }
            aspectBtn.setTitle(" 21:9", for: .normal)
        default:
            mediaPlayer.videoCropGeometry = nil
            UIView.animate(withDuration: 0.2) {
                self.videoView.transform = .identity
            }
            aspectBtn.setTitle(" ملاءمة", for: .normal)
        }
    }

    private func setupDynamicMenus() {
        speedBtn.menu = UIMenu(title: "سرعة التشغيل", children: [
            UIDeferredMenuElement { [weak self] completion in
                guard let self = self else { completion([]); return }
                self.hideTimer?.invalidate()
                let rates: [(String, Float)] = [
                    ("0.5x (بطيء)", 0.5),
                    ("0.75x", 0.75),
                    ("1.0x (عادي)", 1.0),
                    ("1.25x", 1.25),
                    ("1.5x", 1.5),
                    ("2.0x (سريع)", 2.0)
                ]
                completion(rates.map { (label, rate) in
                    UIAction(title: label, state: abs(self.currentRate - rate) < 0.01 ? .on : .off) { _ in
                        self.currentRate = rate
                        self.mediaPlayer.rate = rate
                        self.speedBtn.setTitle(" \(rate == 1.0 ? "1.0x" : "\(rate)x")", for: .normal)
                        self.showBadge("السرعة: \(rate)x")
                        self.scheduleHideHUD()
                    }
                })
            }
        ])

        qualityBtn.menu = UIMenu(title: "الجودة واستقرار البث", children: [
            UIDeferredMenuElement { [weak self] completion in
                guard let self = self else { completion([]); return }
                self.hideTimer?.invalidate()
                var items: [UIMenuElement] = []

                let vIndexes = self.mediaPlayer.videoTrackIndexes as? [NSNumber] ?? []
                let vNames = self.mediaPlayer.videoTrackNames as? [String] ?? []
                var trackActions: [UIAction] = []
                for (i, idxNum) in vIndexes.enumerated() {
                    let idx = idxNum.int32Value
                    if idx == -1 { continue }
                    let name = i < vNames.count ? vNames[i] : "مسار \(i + 1)"
                    trackActions.append(UIAction(title: name, state: self.mediaPlayer.currentVideoTrackIndex == idx ? .on : .off) { _ in
                        self.mediaPlayer.currentVideoTrackIndex = idx
                        self.showBadge("تم تغيير الجودة")
                        self.scheduleHideHUD()
                    })
                }
                if !trackActions.isEmpty {
                    items.append(UIMenu(title: "مسارات الجودة (\(self.detectedResolutionText))", options: .displayInline, children: trackActions))
                }

                let bufferModes: [(String, Int)] = [
                    ("بث سريع (1 ثانية)", 1000),
                    ("متوازن - موصى به (1.5 ثانية)", 1500),
                    ("ضد التقطيع (4 ثوانٍ)", 4000)
                ]
                let bufferActions = bufferModes.map { (title, ms) in
                    UIAction(title: title, state: self.currentCachingMs == ms ? .on : .off) { _ in
                        self.currentCachingMs = ms
                        let savedTime = self.mediaPlayer.time
                        self.showBadge("جاري ضبط البث...")
                        self.startPlayback(cachingMs: ms, seekToTime: savedTime)
                    }
                }
                items.append(UIMenu(title: "التخزين المؤقت (\(self.detectedResolutionText))", options: .displayInline, children: bufferActions))
                completion(items)
            }
        ])

        tracksBtn.menu = UIMenu(title: "الصوت والترجمة", children: [
            UIDeferredMenuElement { [weak self] completion in
                guard let self = self else { completion([]); return }
                self.hideTimer?.invalidate()
                var menus: [UIMenuElement] = []

                let sIndexes = self.mediaPlayer.videoSubTitlesIndexes as? [NSNumber] ?? []
                let sNames = self.mediaPlayer.videoSubTitlesNames as? [String] ?? []
                let realSubCount = sIndexes.filter { $0.int32Value != -1 }.count
                if realSubCount > 0 {
                    var subActions: [UIAction] = []
                    for (i, idxNum) in sIndexes.enumerated() {
                        let idx = idxNum.int32Value
                        let rawName = i < sNames.count ? sNames[i] : "ترجمة \(i + 1)"
                        let low = rawName.lowercased()
                        let isArabic = low.contains("arab") || low.contains("عرب") || low == "ar" || low.contains("[ar]")
                        let name = idx == -1 ? "إيقاف الترجمة" : (isArabic ? "العربية (\(rawName))" : rawName)
                        subActions.append(UIAction(title: name, state: self.mediaPlayer.currentVideoSubTitleIndex == idx ? .on : .off) { _ in
                            self.mediaPlayer.currentVideoSubTitleIndex = idx
                            self.showBadge("الترجمة: \(name)")
                            self.scheduleHideHUD()
                        })
                    }
                    menus.append(UIMenu(title: "الترجمة (Subtitles)", options: .displayInline, children: subActions))
                } else {
                    menus.append(UIAction(title: "الترجمة مدمجة بالفيديو (لا توجد مسارات منفصلة)", attributes: .disabled, handler: { _ in }))
                }

                let aIndexes = self.mediaPlayer.audioTrackIndexes as? [NSNumber] ?? []
                let aNames = self.mediaPlayer.audioTrackNames as? [String] ?? []
                var audioActions: [UIAction] = []
                for (i, idxNum) in aIndexes.enumerated() {
                    let idx = idxNum.int32Value
                    if idx == -1 { continue }
                    let rawName = i < aNames.count ? aNames[i] : "مسار صوت \(i + 1)"
                    let low = rawName.lowercased()
                    let isArabic = low.contains("arab") || low.contains("عرب") || low == "ar" || low.contains("[ar]")
                    let name = isArabic ? "العربية (\(rawName))" : rawName
                    audioActions.append(UIAction(title: name, state: self.mediaPlayer.currentAudioTrackIndex == idx ? .on : .off) { _ in
                        self.mediaPlayer.currentAudioTrackIndex = idx
                        self.showBadge("الصوت: \(name)")
                        self.scheduleHideHUD()
                    })
                }
                if !audioActions.isEmpty {
                    menus.append(UIMenu(title: "مسار الصوت (اللغة)", options: .displayInline, children: audioActions))
                }

                completion(menus)
            }
        ])

        aspectBtn.menu = UIMenu(title: "أبعاد العرض (أو كبّر بإصبعين)", children: [
            UIDeferredMenuElement { [weak self] completion in
                guard let self = self else { completion([]); return }
                self.hideTimer?.invalidate()
                let modes = [
                    "ملء الشاشة",
                    "تكبير سينمائي",
                    "ملاءمة الشاشة",
                    "16:9 عريض",
                    "21:9 سينمائي"
                ]
                completion(modes.map { mode in
                    UIAction(title: mode, state: self.currentAspectMode == mode ? .on : .off) { _ in
                        self.currentAspectMode = mode
                        self.applyCurrentAspectMode()
                        self.showBadge("الأبعاد: \(mode)")
                        self.scheduleHideHUD()
                    }
                })
            }
        ])
    }

    private func startPlayback(cachingMs: Int, seekToTime: VLCTime?) {
        mediaPlayer.drawable = videoView
        mediaPlayer.delegate = self
        let media = VLCMedia(url: streamURL)
        media.addOption(":network-caching=\(cachingMs)")
        media.addOption(":sub-language=ar,ara,arabic")
        media.addOption(":sub-text-encoding=UTF-8")
        mediaPlayer.media = media
        mediaPlayer.play()
        mediaPlayer.rate = currentRate
        if let t = seekToTime, t.intValue > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self.mediaPlayer.time = t
            }
        }
        setHUDHidden(false)
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard !isLocked else { return }
        let x = gesture.location(in: view).x
        if x < view.bounds.width * 0.45 {
            mediaPlayer.jumpBackward(15)
            showBadge("⏪ -15 ثانية")
        } else if x > view.bounds.width * 0.55 {
            mediaPlayer.jumpForward(15)
            showBadge("+15 ثانية ⏩")
        }
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard !isLocked else { return }
        if gesture.state == .began {
            mediaPlayer.rate = 2.0
            showBadge("⏩ تسريع 2.0x", persistent: true)
        } else if gesture.state == .ended || gesture.state == .cancelled {
            mediaPlayer.rate = currentRate
            showBadge("السرعة: \(currentRate)x")
        }
    }

    @objc private func handleVerticalPan(_ gesture: UIPanGestureRecognizer) {
        guard !isLocked else { return }
        let location = gesture.location(in: view)
        let translation = gesture.translation(in: view)

        if gesture.state == .began {
            if location.x < view.bounds.width / 2 {
                initialPanValue = Float(UIScreen.main.brightness)
            } else {
                initialPanValue = Float(mediaPlayer.audio?.volume ?? 100)
            }
        } else if gesture.state == .changed {
            let delta = Float(-translation.y / view.bounds.height)
            if location.x < view.bounds.width / 2 {
                let newBrightness = max(0.05, min(1.0, initialPanValue + delta))
                UIScreen.main.brightness = CGFloat(newBrightness)
                showBadge("☀️ السطوع: \(Int(newBrightness * 100))%")
            } else if let audio = mediaPlayer.audio {
                let newVol = max(0, min(200, Int32(initialPanValue + delta * 150)))
                audio.volume = newVol
                showBadge("🔊 الصوت: \(min(100, Int(newVol)))%")
            }
        }
    }

    private func showBadge(_ text: String, persistent: Bool = false) {
        badgeTimer?.invalidate()
        statusBadge.text = "  \(text)  "
        statusBadge.isHidden = false
        if !persistent {
            badgeTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
                self?.statusBadge.isHidden = true
            }
        }
    }

    private func scheduleHideHUD() {
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: false) { [weak self] _ in
            self?.setHUDHidden(true)
        }
    }

    @objc private func toggleLock() {
        isLocked.toggle()
        hudView.isHidden = isLocked
        unlockOverlayBtn.isHidden = !isLocked
        if !isLocked {
            scheduleHideHUD()
        }
    }

    @objc private func togglePlayPause() {
        let cfg = UIImage.SymbolConfiguration(pointSize: 24, weight: .bold)
        if mediaPlayer.isPlaying {
            mediaPlayer.pause()
            playPauseBtn.setImage(UIImage(systemName: "play.fill", withConfiguration: cfg), for: .normal)
        } else {
            mediaPlayer.play()
            playPauseBtn.setImage(UIImage(systemName: "pause.fill", withConfiguration: cfg), for: .normal)
        }
        scheduleHideHUD()
    }

    @objc private func rewind15() {
        mediaPlayer.jumpBackward(15)
        showBadge("⏪ -15 ثانية")
        scheduleHideHUD()
    }

    @objc private func forward15() {
        mediaPlayer.jumpForward(15)
        showBadge("+15 ثانية ⏩")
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
        badgeTimer?.invalidate()
        mediaPlayer.stop()
        mediaPlayer.drawable = nil
        dismiss(animated: true)
    }

    func mediaPlayerStateChanged(_ aNotification: Notification) {
        DispatchQueue.main.async {
            let cfg = UIImage.SymbolConfiguration(pointSize: 24, weight: .bold)
            switch self.mediaPlayer.state {
            case .playing:
                self.spinner.stopAnimating()
                self.playPauseBtn.setImage(UIImage(systemName: "pause.fill", withConfiguration: cfg), for: .normal)
                self.updateDetectedResolution()
                self.applyCurrentAspectMode()
            case .paused:
                self.spinner.stopAnimating()
                self.playPauseBtn.setImage(UIImage(systemName: "play.fill", withConfiguration: cfg), for: .normal)
            case .buffering, .opening:
                if !self.mediaPlayer.isPlaying {
                    self.spinner.startAnimating()
                }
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

    private func updateDetectedResolution() {
        let size = mediaPlayer.videoSize
        let h = Int(size.height)
        if h >= 2000 {
            detectedResolutionText = "4K UHD"
        } else if h >= 1000 {
            detectedResolutionText = "1080p FHD"
        } else if h >= 700 {
            detectedResolutionText = "720p HD"
        } else if h > 0 {
            detectedResolutionText = "\(h)p SD"
        }
        qualityBtn.setTitle(" \(detectedResolutionText)", for: .normal)
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        DispatchQueue.main.async {
            if self.spinner.isAnimating {
                self.spinner.stopAnimating()
            }
            if self.detectedResolutionText == "تلقائي" && self.mediaPlayer.videoSize.height > 0 {
                self.updateDetectedResolution()
                self.applyCurrentAspectMode()
            }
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
