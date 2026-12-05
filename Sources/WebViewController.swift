import UIKit
import WebKit

private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(_ delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

final class WebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, UIGestureRecognizerDelegate {
    private var webView: WKWebView!
    private var popupWebView: WKWebView?
    private var popupContainer: UIView?
    private var downloadDestinations: [ObjectIdentifier: URL] = [:]
    private var isDarkBackground: Bool?

    private let progressView = UIProgressView(progressViewStyle: .bar)
    private var progressObservation: NSKeyValueObservation?

    private let geminiURL = URL(string: "https://gemini.google.com/app")!
    private let googleLoginURL = URL(string: "https://accounts.google.com")!

    private let mobileSafariUA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1"
    private let desktopSafariUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"
    private var isDesktopMode = false

    private var adaptiveGeminiBackground: UIColor {
        UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 19/255, green: 19/255, blue: 20/255, alpha: 1.0)
                : UIColor.white
        }
    }

    // Vá hàm JS mới cho WebKit iOS 14/15 + đồng bộ màu thanh trạng thái ở main frame
    private let injectScript = """
    (function() {
      if (!Array.prototype.at) {
        Object.defineProperty(Array.prototype, 'at', {
          value: function(n) {
            n = Math.trunc(n) || 0;
            if (n < 0) n += this.length;
            if (n < 0 || n >= this.length) return undefined;
            return this[n];
          }, writable: true, configurable: true
        });
      }
      if (!String.prototype.at) {
        Object.defineProperty(String.prototype, 'at', {
          value: function(n) {
            n = Math.trunc(n) || 0;
            if (n < 0) n += this.length;
            if (n < 0 || n >= this.length) return undefined;
            return this[n];
          }, writable: true, configurable: true
        });
      }
      if (!Object.hasOwn) {
        Object.hasOwn = function(obj, prop) {
          return Object.prototype.hasOwnProperty.call(obj, prop);
        };
      }
      if (!String.prototype.replaceAll) {
        String.prototype.replaceAll = function(search, replacement) {
          return this.split(search).join(replacement);
        };
      }
      if (!Array.prototype.findLast) {
        Array.prototype.findLast = function(cb, thisArg) {
          for (var i = this.length - 1; i >= 0; i--) {
            if (cb.call(thisArg, this[i], i, this)) return this[i];
          }
          return undefined;
        };
      }
      if (!Array.prototype.findLastIndex) {
        Array.prototype.findLastIndex = function(cb, thisArg) {
          for (var i = this.length - 1; i >= 0; i--) {
            if (cb.call(thisArg, this[i], i, this)) return i;
          }
          return -1;
        };
      }
      if (!Array.prototype.toSorted) {
        Object.defineProperty(Array.prototype, 'toSorted', {
          value: function(compareFn) {
            return Array.prototype.slice.call(this).sort(compareFn);
          }, writable: true, configurable: true
        });
      }
      if (!Array.prototype.toReversed) {
        Object.defineProperty(Array.prototype, 'toReversed', {
          value: function() {
            return Array.prototype.slice.call(this).reverse();
          }, writable: true, configurable: true
        });
      }
      if (!Array.prototype.toSpliced) {
        Object.defineProperty(Array.prototype, 'toSpliced', {
          value: function(start, deleteCount) {
            var copy = Array.prototype.slice.call(this);
            var args = Array.prototype.slice.call(arguments);
            Array.prototype.splice.apply(copy, args);
            return copy;
          }, writable: true, configurable: true
        });
      }
      if (!Array.prototype.with) {
        Object.defineProperty(Array.prototype, 'with', {
          value: function(index, value) {
            var len = this.length >>> 0;
            var relativeIndex = Math.trunc(index) || 0;
            var actualIndex = relativeIndex < 0 ? len + relativeIndex : relativeIndex;
            if (actualIndex < 0 || actualIndex >= len) {
              throw new RangeError('Invalid index');
            }
            var copy = Array.prototype.slice.call(this);
            copy[actualIndex] = value;
            return copy;
          }, writable: true, configurable: true
        });
      }
      if (typeof Promise !== 'undefined' && !Promise.withResolvers) {
        Promise.withResolvers = function() {
          var resolve, reject;
          var promise = new Promise(function(res, rej) {
            resolve = res;
            reject = rej;
          });
          return { promise: promise, resolve: resolve, reject: reject };
        };
      }
      if (typeof crypto !== 'undefined' && !crypto.randomUUID) {
        crypto.randomUUID = function() {
          return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function(c) {
            var r = Math.random() * 16 | 0, v = c === 'x' ? r : (r & 0x3 | 0x8);
            return v.toString(16);
          });
        };
      }

      if (window === window.top) {
        var lastBg = '';
        var themeObserver = null;
        function syncBg() {
          try {
            if (!document.body) return;
            var bg = window.getComputedStyle(document.body).backgroundColor;
            if (bg && bg !== 'rgba(0, 0, 0, 0)' && bg !== 'transparent' && bg !== lastBg) {
              lastBg = bg;
              window.webkit.messageHandlers.themeColor.postMessage(bg);
            }
          } catch (e) {}
        }
        function attachThemeObserver() {
          syncBg();
          if (typeof MutationObserver === 'undefined') return;
          if (!themeObserver) {
            themeObserver = new MutationObserver(syncBg);
          }
          if (document.documentElement) {
            themeObserver.observe(document.documentElement, {
              attributes: true,
              attributeFilter: ['style', 'class', 'data-theme', 'data-dark-mode']
            });
          }
          if (document.body) {
            themeObserver.observe(document.body, {
              attributes: true,
              attributeFilter: ['style', 'class', 'data-theme', 'data-dark-mode']
            });
          }
        }
        window.addEventListener('DOMContentLoaded', attachThemeObserver);
        window.addEventListener('load', attachThemeObserver);

        function normalizeCameraImage(f, idx) {
          var needs = !/\\.[a-z0-9]{2,5}$/i.test(f.name) ||
            !f.type || f.type === 'image/heic' || f.type === 'image/heif' ||
            f.type === 'application/octet-stream';
          if (!needs && (!f.type || f.type.indexOf('image/') !== 0)) {
            return Promise.resolve(f);
          }
          return new Promise(function(resolve) {
            var settled = false;
            var objUrl = null;
            var timer = null;
            function fallbackFile() {
              if (settled) return;
              settled = true;
              if (timer) clearTimeout(timer);
              if (objUrl) { try { URL.revokeObjectURL(objUrl); } catch (e) {} }
              var base = (f.name || ('photo-' + Date.now() + '-' + idx)).replace(/\\.[^.]*$/, '');
              if (!base) base = 'photo-' + Date.now() + '-' + idx;
              try {
                resolve(new File([f], base + '.jpg', { type: 'image/jpeg', lastModified: f.lastModified || Date.now() }));
              } catch (e) {
                resolve(f);
              }
            }
            try {
              objUrl = URL.createObjectURL(f);
              var img = new Image();
              timer = setTimeout(fallbackFile, 4000);
              img.onload = function() {
                if (settled) return;
                try {
                  var maxEdge = 2048;
                  var w = img.naturalWidth || img.width;
                  var h = img.naturalHeight || img.height;
                  if (!w || !h) { fallbackFile(); return; }
                  if (w > maxEdge || h > maxEdge) {
                    if (w >= h) { h = Math.round(h * maxEdge / w); w = maxEdge; }
                    else { w = Math.round(w * maxEdge / h); h = maxEdge; }
                  }
                  var canvas = document.createElement('canvas');
                  canvas.width = w;
                  canvas.height = h;
                  var ctx = canvas.getContext('2d');
                  if (!ctx) { fallbackFile(); return; }
                  ctx.drawImage(img, 0, 0, w, h);
                  canvas.toBlob(function(blob) {
                    if (settled) return;
                    if (!blob) { fallbackFile(); return; }
                    settled = true;
                    if (timer) clearTimeout(timer);
                    try { URL.revokeObjectURL(objUrl); } catch (e) {}
                    var fname = 'photo-' + Date.now() + (idx ? ('-' + idx) : '') + '.jpg';
                    try {
                      resolve(new File([blob], fname, { type: 'image/jpeg', lastModified: Date.now() }));
                    } catch (e) {
                      resolve(f);
                    }
                  }, 'image/jpeg', 0.9);
                } catch (err) {
                  fallbackFile();
                }
              };
              img.onerror = fallbackFile;
              img.src = objUrl;
            } catch (err) {
              fallbackFile();
            }
          });
        }

        document.addEventListener('change', function(e) {
          var input = e && e.target;
          if (!input || input.tagName !== 'INPUT' || input.type !== 'file') return;
          if (input.__heSkip) {
            input.__heSkip = false;
            return;
          }
          if (!input.files || input.files.length === 0 || typeof DataTransfer === 'undefined') return;
          var origFiles = Array.prototype.slice.call(input.files);
          var hasCapture = input.hasAttribute('capture');
          var needsFix = hasCapture || origFiles.some(function(f) {
            return !/\\.[a-z0-9]{2,5}$/i.test(f.name) ||
              !f.type || f.type === 'image/heic' || f.type === 'image/heif' ||
              f.type === 'application/octet-stream';
          });
          if (!needsFix) return;

          e.stopImmediatePropagation();
          e.preventDefault();
          Promise.all(origFiles.map(function(f, idx) {
            var fileNeeds = hasCapture || !/\\.[a-z0-9]{2,5}$/i.test(f.name) ||
              !f.type || f.type === 'image/heic' || f.type === 'image/heif' ||
              f.type === 'application/octet-stream';
            return fileNeeds ? normalizeCameraImage(f, idx) : Promise.resolve(f);
          })).then(function(fixedFiles) {
            try {
              var dt = new DataTransfer();
              fixedFiles.forEach(function(rf) { dt.items.add(rf); });
              input.files = dt.files;
            } catch (err) {}
            input.__heSkip = true;
            input.dispatchEvent(new Event('change', { bubbles: true }));
          });
        }, true);
      }
    })();
    """

    override var canBecomeFirstResponder: Bool { true }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        if let isDark = isDarkBackground {
            return isDark ? .lightContent : .darkContent
        }
        return .default
    }

    deinit {
        progressObservation?.invalidate()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "themeColor")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = adaptiveGeminiBackground
        setupWebView()
        setupProgressBar()
        setupQuickMenuGesture()
        loadURL(geminiURL)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    // Lắc máy để mở menu ẩn
    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake {
            openMenu()
        }
    }

    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        if let picker = viewControllerToPresent as? UIImagePickerController, picker.sourceType == .camera {
            picker.modalPresentationStyle = .fullScreen
        }
        super.present(viewControllerToPresent, animated: flag, completion: completion)
    }

    // MARK: - Cấu hình WebView tràn viền

    private func setupWebView() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let script = WKUserScript(source: injectScript, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        config.userContentController.addUserScript(script)
        config.userContentController.add(WeakScriptHandler(self), name: "themeColor")

        webView = WKWebView(frame: .zero, configuration: config)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = mobileSafariUA
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.contentInsetAdjustmentBehavior = .never

        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }

    private func setupProgressBar() {
        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.trackTintColor = .clear
        progressView.progressTintColor = UIColor(red: 66/255, green: 133/255, blue: 244/255, alpha: 1.0)
        view.addSubview(progressView)

        NSLayoutConstraint.activate([
            progressView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progressView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 2)
        ])

        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
            guard let self = self else { return }
            let progress = Float(view.estimatedProgress)
            self.progressView.isHidden = progress >= 1.0
            self.progressView.setProgress(progress, animated: true)
        }
    }

    // Chạm 2 ngón tay 2 lần để mở menu ẩn
    private func setupQuickMenuGesture() {
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(openMenu))
        doubleTap.numberOfTouchesRequired = 2
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        webView.addGestureRecognizer(doubleTap)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    private func loadURL(_ url: URL) {
        webView.load(URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30))
    }

    // MARK: - Đồng bộ màu nền thanh trạng thái

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "themeColor", let rgbString = message.body as? String else { return }
        if let parsed = parseRGB(rgbString) {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.view.backgroundColor = parsed.color
                self.isDarkBackground = parsed.isDark
                self.setNeedsStatusBarAppearanceUpdate()
            }
        }
    }

    private func parseRGB(_ text: String) -> (color: UIColor, isDark: Bool)? {
        let cleaned = text
            .replacingOccurrences(of: "rgba(", with: "")
            .replacingOccurrences(of: "rgb(", with: "")
            .replacingOccurrences(of: ")", with: "")
        let parts = cleaned.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count >= 3 else { return nil }
        let r = parts[0], g = parts[1], b = parts[2]
        let luminance = 0.299 * r + 0.587 * g + 0.114 * b
        let color = UIColor(red: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: 1.0)
        return (color, luminance < 128.0)
    }

    // MARK: - Menu ẩn (Lắc máy hoặc chạm 2 ngón tay 2 lần)

    @objc private func openMenu() {
        guard presentedViewController == nil else { return }
        let sheet = UIAlertController(title: "Gemini", message: "Mẹo: Lắc máy hoặc chạm 2 ngón 2 lần để mở menu này", preferredStyle: .actionSheet)

        sheet.addAction(UIAlertAction(title: "Trang chủ Gemini", style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.loadURL(self.geminiURL)
        })

        sheet.addAction(UIAlertAction(title: "Tải lại trang", style: .default) { [weak self] _ in
            self?.webView.reload()
        })

        sheet.addAction(UIAlertAction(title: "Đăng nhập tài khoản Google", style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.loadURL(self.googleLoginURL)
        })

        let uaTitle = isDesktopMode ? "Chuyển giao diện Di động" : "Chuyển giao diện Máy tính (fix lỗi 403)"
        sheet.addAction(UIAlertAction(title: uaTitle, style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.isDesktopMode.toggle()
            self.webView.customUserAgent = self.isDesktopMode ? self.desktopSafariUA : self.mobileSafariUA
            self.webView.reload()
        })

        sheet.addAction(UIAlertAction(title: "Xóa Cookie & Đăng xuất", style: .destructive) { [weak self] _ in
            self?.clearAllData()
        })

        sheet.addAction(UIAlertAction(title: "Đóng", style: .cancel))

        if let popover = sheet.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        present(sheet, animated: true)
    }

    private func clearAllData() {
        let store = WKWebsiteDataStore.default()
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { [weak self] in
            guard let self = self else { return }
            self.loadURL(self.geminiURL)
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if #available(iOS 14.5, *), navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }

        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        let scheme = (url.scheme ?? "").lowercased()
        if ["http", "https", "about", "blob", "data"].contains(scheme) {
            decisionHandler(.allow)
        } else {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            decisionHandler(.cancel)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if #available(iOS 14.5, *), !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
        } else {
            decisionHandler(.allow)
        }
    }

    @available(iOS 14.5, *)
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    @available(iOS 14.5, *)
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled { return }
        guard presentedViewController == nil else { return }

        let alert = UIAlertController(title: "Không kết nối được", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Thử lại", style: .default) { _ in webView.reload() })
        alert.addAction(UIAlertAction(title: "Đóng", style: .cancel))
        present(alert, animated: true)
    }

    // MARK: - WKUIDelegate (Popup OAuth, Camera/Mic, Alert JS)

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard navigationAction.targetFrame == nil else { return nil }
        closePopup()

        let childWebView = WKWebView(frame: .zero, configuration: configuration)
        childWebView.translatesAutoresizingMaskIntoConstraints = false
        childWebView.customUserAgent = isDesktopMode ? desktopSafariUA : mobileSafariUA
        childWebView.navigationDelegate = self
        childWebView.uiDelegate = self

        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = adaptiveGeminiBackground

        let closeBtn = UIButton(type: .system)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.setTitle("Đóng", for: .normal)
        closeBtn.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        closeBtn.addTarget(self, action: #selector(closePopup), for: .touchUpInside)

        container.addSubview(closeBtn)
        container.addSubview(childWebView)
        view.addSubview(container)

        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            container.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            closeBtn.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
            closeBtn.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            closeBtn.heightAnchor.constraint(equalToConstant: 32),

            childWebView.topAnchor.constraint(equalTo: closeBtn.bottomAnchor, constant: 4),
            childWebView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            childWebView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            childWebView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        popupContainer = container
        popupWebView = childWebView
        return childWebView
    }

    func webViewDidClose(_ webView: WKWebView) {
        if webView == popupWebView {
            closePopup()
        }
    }

    @objc private func closePopup() {
        popupWebView?.navigationDelegate = nil
        popupWebView?.uiDelegate = nil
        popupWebView?.removeFromSuperview()
        popupContainer?.removeFromSuperview()
        popupWebView = nil
        popupContainer = nil
    }

    @available(iOS 15.0, *)
    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        if origin.host.hasSuffix("google.com") {
            decisionHandler(.grant)
        } else {
            decisionHandler(.prompt)
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        guard presentedViewController == nil else {
            completionHandler()
            return
        }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        guard presentedViewController == nil else {
            completionHandler(false)
            return
        }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Đồng ý", style: .default) { _ in completionHandler(true) })
        alert.addAction(UIAlertAction(title: "Hủy", style: .cancel) { _ in completionHandler(false) })
        present(alert, animated: true)
    }
}

// MARK: - Hỗ trợ tải ảnh / tệp từ Gemini và lưu vào máy

@available(iOS 14.5, *)
extension WebViewController: WKDownloadDelegate {
    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let name = suggestedFilename.isEmpty ? "gemini-image.png" : suggestedFilename
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        downloadDestinations[ObjectIdentifier(download)] = dest
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let fileURL = downloadDestinations.removeValue(forKey: ObjectIdentifier(download)) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.presentedViewController == nil else { return }
            let shareSheet = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
            if let popover = shareSheet.popoverPresentationController {
                popover.sourceView = self.view
                popover.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
            }
            self.present(shareSheet, animated: true)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadDestinations.removeValue(forKey: ObjectIdentifier(download))
    }
}
