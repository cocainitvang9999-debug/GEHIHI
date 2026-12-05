import UIKit
import WebKit
import PhotosUI
import UniformTypeIdentifiers
import ImageIO
#if canImport(libwebp)
import libwebp
#endif

private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(_ delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

final class WebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, UIGestureRecognizerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate, PHPickerViewControllerDelegate {
    private var webView: WKWebView!
    private var popupWebView: WKWebView?
    private var popupContainer: UIView?
    private var downloadDestinations: [ObjectIdentifier: URL] = [:]
    private var isDarkBackground: Bool?
    private var isPastingImage = false

    private let quickActionStack = UIStackView()
    private var quickActionButtons: [UIButton] = []
    private var quickActionBottomConstraint: NSLayoutConstraint?
    private var isQuickBarExpanded = false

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

    // Vá hàm JS mới cho WebKit iOS cũ + đồng bộ màu nền + sửa carousel tràn viền + helper focus/paste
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
      if (typeof URL !== 'undefined' && !URL.canParse) {
        URL.canParse = function(url, base) {
          try {
            new URL(url, base);
            return true;
          } catch (e) {
            return false;
          }
        };
      }
      if (typeof Object.groupBy !== 'function') {
        Object.groupBy = function(items, callbackFn) {
          var obj = Object.create(null);
          var i = 0;
          for (var item of items) {
            var key = callbackFn(item, i++);
            if (!Object.prototype.hasOwnProperty.call(obj, key)) {
              obj[key] = [];
            }
            obj[key].push(item);
          }
          return obj;
        };
      }
      if (typeof AbortSignal !== 'undefined' && !AbortSignal.any && typeof AbortController !== 'undefined') {
        AbortSignal.any = function(signals) {
          var controller = new AbortController();
          var list = Array.from(signals || []);
          for (var i = 0; i < list.length; i++) {
            var sig = list[i];
            if (!sig) continue;
            if (sig.aborted) {
              controller.abort(sig.reason);
              return controller.signal;
            }
            (function(s) {
              s.addEventListener('abort', function() {
                controller.abort(s.reason);
              }, { once: true });
            })(sig);
          }
          return controller.signal;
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

        // Fix thanh carousel ngang của Gemini bị căn giữa tràn mép trái trên WebKit iOS 15
        var carouselRaf = 0;
        function fixOverflowCarousels() {
          if (!document.body) return;
          var nodes = document.querySelectorAll('div, ul, nav');
          for (var i = 0; i < nodes.length; i++) {
            var el = nodes[i];
            if (!el || el.children.length < 1) continue;
            var h = el.clientHeight;
            if (h < 40 || h > 240) continue;
            var cs = window.getComputedStyle(el);
            var ox = cs.overflowX;
            if (ox !== 'auto' && ox !== 'scroll' && ox !== 'overlay') continue;
            if (el.scrollWidth <= el.clientWidth + 4) continue;

            var disp = cs.display || '';
            var jc = cs.justifyContent || '';
            var fixedAny = false;
            if ((disp.indexOf('flex') !== -1 || disp.indexOf('grid') !== -1) &&
                (jc === 'center' || jc === 'space-around' || jc === 'space-evenly')) {
              el.style.setProperty('justify-content', disp.indexOf('grid') !== -1 ? 'start' : 'flex-start', 'important');
              fixedAny = true;
            } else if (el.children.length === 1) {
              var fc = el.children[0];
              var fcs = window.getComputedStyle(fc);
              var fdisp = fcs.display || '';
              var fjc = fcs.justifyContent || '';
              if ((fdisp.indexOf('flex') !== -1 || fdisp.indexOf('grid') !== -1) &&
                  (fjc === 'center' || fjc === 'space-around' || fjc === 'space-evenly')) {
                fc.style.setProperty('justify-content', fdisp.indexOf('grid') !== -1 ? 'start' : 'flex-start', 'important');
                fixedAny = true;
              }
            }
            if (fixedAny) {
              el.style.webkitOverflowScrolling = 'touch';
              if (!el.__heCarouselFixed) {
                el.__heCarouselFixed = true;
                el.scrollLeft = 0;
              }
            }
          }
        }
        function scheduleCarouselFix() {
          if (carouselRaf) return;
          carouselRaf = requestAnimationFrame(function() {
            carouselRaf = 0;
            fixOverflowCarousels();
          });
        }
        function startCarouselObserver() {
          scheduleCarouselFix();
          if (typeof MutationObserver === 'undefined' || !document.body || document.body.__heCarouselObs) return;
          document.body.__heCarouselObs = true;
          var mo = new MutationObserver(function(muts) {
            for (var i = 0; i < muts.length; i++) {
              if (muts[i].addedNodes && muts[i].addedNodes.length > 0) {
                scheduleCarouselFix();
                setTimeout(scheduleCarouselFix, 160);
                break;
              }
            }
          });
          mo.observe(document.body, { childList: true, subtree: true });
        }
        window.addEventListener('DOMContentLoaded', startCarouselObserver);
        window.addEventListener('load', startCarouselObserver);
        document.addEventListener('click', function() { setTimeout(scheduleCarouselFix, 180); }, true);

        window.__geminiFocusComposer = function() {
          var el = document.querySelector('.ql-editor[contenteditable="true"], [contenteditable="true"][role="textbox"], [contenteditable="true"], textarea');
          if (!el) return false;
          try {
            el.focus();
            if (el.isContentEditable && window.getSelection && document.createRange) {
              var sel = window.getSelection();
              var range = document.createRange();
              range.selectNodeContents(el);
              range.collapse(false);
              sel.removeAllRanges();
              sel.addRange(range);
            }
            return true;
          } catch (e) {
            return false;
          }
        };

        function isGeminiPlusButton(btn) {
          if (!btn || btn.closest('[contenteditable="true"]')) return false;
          var r = btn.getBoundingClientRect();
          if (r.width <= 0 || r.height <= 0 || r.width > 72 || r.height > 72) return false;
          if (r.top < window.innerHeight - 115 || r.left > window.innerWidth * 0.45) return false;
          var label = (
            (btn.getAttribute('aria-label') || '') + ' ' +
            (btn.getAttribute('mattooltip') || '') + ' ' +
            (btn.getAttribute('data-tooltip') || '') + ' ' +
            (btn.getAttribute('title') || '')
          ).toLowerCase();
          if (/(remove|delete|close|cancel|clear|xóa|đóng|hủy|edit|sketch|preview|model|voice|mic|send|hydrogen|gemini)/.test(label)) return false;
          if (/(add|upload|attach|thêm|tải lên|đính kèm)/.test(label)) return true;
          var txt = (btn.innerText || btn.textContent || '').trim().toLowerCase();
          return txt === '+' || txt === 'add';
        }

        document.addEventListener('click', function(e) {
          var btn = e.target && e.target.closest ? e.target.closest('button, [role="button"]') : null;
          if (btn && isGeminiPlusButton(btn)) {
            if (window.__geminiAllowWebPlusOnce) {
              window.__geminiAllowWebPlusOnce = false;
              return;
            }
            e.preventDefault();
            e.stopImmediatePropagation();
            var composerBox = btn.closest('form, .input-area-container, [class*="input-area"], [class*="composer"]');
            var topEdge = composerBox ? composerBox.getBoundingClientRect().top : (btn.getBoundingClientRect().top - 56);
            var offset = Math.max(120, Math.min(260, Math.round(window.innerHeight - topEdge + 12)));
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.toggleQuickBar) {
              window.webkit.messageHandlers.toggleQuickBar.postMessage({ action: 'toggle', offset: offset });
            }
            return;
          }
          if (window.__geminiQuickBarOpen) {
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.toggleQuickBar) {
              window.webkit.messageHandlers.toggleQuickBar.postMessage({ action: 'close' });
            }
          }
        }, true);

        window.__geminiOpenWebFiles = function() {
          window.__geminiAllowWebPlusOnce = true;
          var selectors = [
            'button[aria-label*="Add"]',
            'button[aria-label*="Upload"]',
            'button[aria-label*="file"]',
            'button[aria-label*="Thêm"]',
            'button[aria-label*="Tải"]',
            'button[mattooltip*="Add"]',
            '.upload-card-button'
          ];
          for (var i = 0; i < selectors.length; i++) {
            var btn = document.querySelector(selectors[i]);
            if (btn) {
              btn.click();
              return true;
            }
          }
          window.__geminiAllowWebPlusOnce = false;
          var inp = document.querySelector('input[type="file"]');
          if (inp) {
            inp.click();
            return true;
          }
          return false;
        };

        window.__geminiInjectHeavyImage = function(b64, filename, mimeType) {
          try {
            var bin = atob(b64);
            var bytes = new Uint8Array(bin.length);
            for (var i = 0; i < bin.length; i++) {
              bytes[i] = bin.charCodeAt(i);
            }
            var safeMime = mimeType || 'image/jpeg';
            var fname = filename || ('IMG_' + Date.now() + (safeMime === 'image/webp' ? '.webp' : '.jpg'));
            var file = new File([bytes], fname, {
              type: safeMime,
              lastModified: Date.now()
            });
            var dt = new DataTransfer();
            dt.items.add(file);

            if (window.__geminiFocusComposer) {
              window.__geminiFocusComposer();
            }
            var composer = document.querySelector('.ql-editor[contenteditable="true"], [contenteditable="true"][role="textbox"], [contenteditable="true"], textarea');
            if (composer && typeof ClipboardEvent !== 'undefined') {
              var pasteEv = new ClipboardEvent('paste', {
                bubbles: true,
                cancelable: true,
                clipboardData: dt
              });
              if (!pasteEv.clipboardData || !pasteEv.clipboardData.files || pasteEv.clipboardData.files.length === 0) {
                try { Object.defineProperty(pasteEv, 'clipboardData', { value: dt }); } catch (err) {}
              }
              composer.dispatchEvent(pasteEv);
              return 'paste';
            }

            var inp = document.querySelector('input[type="file"]');
            if (inp) {
              inp.files = dt.files;
              inp.dispatchEvent(new Event('change', { bubbles: true }));
              return 'input';
            }
            return 'none';
          } catch (e) {
            return 'error';
          }
        };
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
        NotificationCenter.default.removeObserver(self)
        progressObservation?.invalidate()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "themeColor")
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "toggleQuickBar")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = adaptiveGeminiBackground
        setupWebView()
        setupProgressBar()
        setupQuickActionBar()
        setupQuickMenuGesture()
        setupKeyboardObservers()
        updateQuickActionBarAppearance()
        loadURL(geminiURL)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateQuickActionBarAppearance()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !isPastingImage {
            becomeFirstResponder()
        }
    }

    // Lắc máy để mở menu ẩn
    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake {
            openMenu()
        }
    }

    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        if let picker = viewControllerToPresent as? UIImagePickerController, picker.sourceType == .camera {
            if picker.delegate !== self {
                picker.delegate?.imagePickerControllerDidCancel?(picker)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    guard let self = self else { return }
                    if self.presentedViewController != nil {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                            self?.presentNativeCamera()
                        }
                    } else {
                        self.presentNativeCamera()
                    }
                }
                return
            }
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
        config.userContentController.add(WeakScriptHandler(self), name: "toggleQuickBar")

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

    // MARK: - Thanh nút nổi bật lên khi bấm nút + (Ảnh / Camera / Tệp / Menu)

    private func makeCircleButton(symbol: String, diameter: CGFloat, label: String, action: Selector) -> UIButton {
        let btn = UIButton(type: .system)
        btn.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        btn.setImage(UIImage(systemName: symbol, withConfiguration: cfg), for: .normal)
        btn.accessibilityLabel = label
        btn.layer.cornerRadius = diameter / 2.0
        btn.layer.masksToBounds = false
        btn.addTarget(self, action: action, for: .touchUpInside)
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: diameter),
            btn.heightAnchor.constraint(equalToConstant: diameter)
        ])
        return btn
    }

    private func setupQuickActionBar() {
        quickActionStack.translatesAutoresizingMaskIntoConstraints = false
        quickActionStack.axis = .horizontal
        quickActionStack.alignment = .center
        quickActionStack.spacing = 10
        quickActionStack.isHidden = true
        quickActionStack.alpha = 0.0
        quickActionStack.isUserInteractionEnabled = false

        let photoBtn = makeCircleButton(symbol: "photo", diameter: 40, label: "Chọn ảnh", action: #selector(handleQuickPhotoTap))
        let camBtn = makeCircleButton(symbol: "camera", diameter: 40, label: "Chụp ảnh", action: #selector(handleQuickCameraTap))
        let fileBtn = makeCircleButton(symbol: "doc", diameter: 40, label: "Mở menu tệp", action: #selector(handleQuickFileTap))
        let menuBtn = makeCircleButton(symbol: "ellipsis", diameter: 40, label: "Menu", action: #selector(openMenu))
        quickActionButtons = [photoBtn, camBtn, fileBtn, menuBtn]

        for btn in quickActionButtons {
            quickActionStack.addArrangedSubview(btn)
        }

        view.addSubview(quickActionStack)
        let bottomConstraint = quickActionStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -136)
        quickActionBottomConstraint = bottomConstraint
        NSLayoutConstraint.activate([
            quickActionStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            bottomConstraint
        ])
    }

    private func setQuickBarVisible(_ visible: Bool, bottomOffset: CGFloat? = nil) {
        if visible {
            isQuickBarExpanded = true
            if let offset = bottomOffset {
                let clamped = max(120.0, min(260.0, offset))
                quickActionBottomConstraint?.constant = -clamped
            }
            quickActionStack.isHidden = false
            quickActionStack.alpha = 1.0
            quickActionStack.isUserInteractionEnabled = true
            view.layoutIfNeeded()
            webView.evaluateJavaScript("window.__geminiQuickBarOpen = true;", completionHandler: nil)

            for (idx, btn) in quickActionButtons.enumerated() {
                btn.alpha = 0.0
                btn.transform = CGAffineTransform(translationX: 0, y: 24).scaledBy(x: 0.65, y: 0.65)
                UIView.animate(
                    withDuration: 0.34,
                    delay: Double(idx) * 0.03,
                    usingSpringWithDamping: 0.76,
                    initialSpringVelocity: 0.6,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    btn.alpha = 1.0
                    btn.transform = .identity
                }
            }
        } else {
            isQuickBarExpanded = false
            quickActionStack.isUserInteractionEnabled = false
            webView.evaluateJavaScript("window.__geminiQuickBarOpen = false;", completionHandler: nil)

            UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState]) {
                for btn in self.quickActionButtons {
                    btn.alpha = 0.0
                    btn.transform = CGAffineTransform(translationX: 0, y: 18).scaledBy(x: 0.7, y: 0.7)
                }
            } completion: { _ in
                if !self.isQuickBarExpanded {
                    self.quickActionStack.isHidden = true
                    self.quickActionStack.alpha = 0.0
                    for btn in self.quickActionButtons {
                        btn.transform = .identity
                    }
                }
            }
        }
    }

    private func updateQuickActionBarAppearance() {
        let dark = isDarkBackground ?? (traitCollection.userInterfaceStyle == .dark)
        let bgColor = dark ? UIColor(red: 36/255, green: 37/255, blue: 40/255, alpha: 0.95) : UIColor.white
        let tintColor = dark
            ? UIColor(red: 227/255, green: 227/255, blue: 227/255, alpha: 1.0)
            : UIColor(red: 32/255, green: 33/255, blue: 36/255, alpha: 1.0)

        for btn in quickActionButtons {
            btn.backgroundColor = bgColor
            btn.tintColor = tintColor
            if dark {
                btn.layer.borderColor = UIColor(white: 1.0, alpha: 0.14).cgColor
                btn.layer.borderWidth = 0.75
                btn.layer.shadowOpacity = 0.0
            } else {
                btn.layer.borderWidth = 0.0
                btn.layer.shadowColor = UIColor.black.cgColor
                btn.layer.shadowOpacity = 0.14
                btn.layer.shadowRadius = 6
                btn.layer.shadowOffset = CGSize(width: 0, height: 2)
            }
        }
    }

    private func setupKeyboardObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillShow),
            name: UIResponder.keyboardWillShowNotification,
            object: nil
        )
    }

    @objc private func handleKeyboardWillShow() {
        if isQuickBarExpanded {
            setQuickBarVisible(false)
        }
    }

    @objc private func handleQuickPhotoTap() {
        setQuickBarVisible(false)
        presentNativePhotoLibrary()
    }

    @objc private func handleQuickCameraTap() {
        setQuickBarVisible(false)
        presentNativeCamera()
    }

    @objc private func handleQuickFileTap() {
        setQuickBarVisible(false)
        webView.evaluateJavaScript("window.__geminiOpenWebFiles && window.__geminiOpenWebFiles();", completionHandler: nil)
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

    // MARK: - Đồng bộ màu nền thanh trạng thái & Pasteboard Image Pipeline

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "toggleQuickBar", let payload = message.body as? [String: Any],
           let action = payload["action"] as? String {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if action == "toggle" {
                    let offsetNum = payload["offset"] as? NSNumber
                    let offset = offsetNum.map { CGFloat($0.doubleValue) }
                    self.setQuickBarVisible(!self.isQuickBarExpanded, bottomOffset: offset)
                } else if action == "close", self.isQuickBarExpanded {
                    self.setQuickBarVisible(false)
                }
            }
            return
        }
        guard message.name == "themeColor", let rgbString = message.body as? String else { return }
        if let parsed = parseRGB(rgbString) {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.view.backgroundColor = parsed.color
                self.isDarkBackground = parsed.isDark
                self.setNeedsStatusBarAppearanceUpdate()
                self.updateQuickActionBarAppearance()
            }
        }
    }

    private func pasteImageToGemini(_ image: UIImage) {
        DispatchQueue.main.async { [weak self] in
            self?.isPastingImage = true
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self, let encoded = self.prepareOptimizedImageData(from: image, maxBytes: 280_000) else {
                DispatchQueue.main.async { self?.isPastingImage = false }
                return
            }
            let b64 = encoded.data.base64EncodedString()
            let fname = "IMG_\(Int(Date().timeIntervalSince1970 * 1000)).\(encoded.ext)"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self = self else { return }
                self.webView.callAsyncJavaScript(
                    "return window.__geminiInjectHeavyImage ? window.__geminiInjectHeavyImage(b64, name, mime) : 'missing';",
                    arguments: ["b64": b64, "name": fname, "mime": encoded.mime],
                    in: nil,
                    in: .page,
                    completionHandler: { [weak self] _ in
                        self?.isPastingImage = false
                    }
                )
            }
        }
    }

    private func presentNativePhotoLibrary() {
        guard presentedViewController == nil else { return }
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else { return }
        provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
            guard let self = self, let image = object as? UIImage else { return }
            self.pasteImageToGemini(image)
        }
    }

    private func presentNativeCamera() {
        guard presentedViewController == nil else { return }
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            let alert = UIAlertController(title: "Không có Camera", message: "Thiết bị không hỗ trợ chụp ảnh.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
            return
        }
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = ["public.image"]
        picker.modalPresentationStyle = .fullScreen
        picker.delegate = self
        present(picker, animated: true)
    }

    private func renderImage(_ image: UIImage, maxDimension: CGFloat) -> UIImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let ratio = min(1.0, maxDimension / max(size.width, size.height))
        let targetSize = CGSize(width: floor(size.width * ratio), height: floor(size.height * ratio))

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    private func encodeImageIOJPEG(_ image: UIImage, quality: CGFloat) -> Data? {
        guard let cgImage = image.cgImage else { return nil }
        let outData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(outData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImageDestinationOptimizeColorForSharing: true
        ]
        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return outData as Data
    }

    #if canImport(libwebp)
    private func encodeWebP(_ image: UIImage, quality: Float) -> Data? {
        guard let cgImage = image.cgImage else { return nil }
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        let bytesPerRow = w * 4
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? Optional(CGColorSpaceCreateDeviceRGB()),
              let ctx = CGContext(
                  data: nil,
                  width: w,
                  height: h,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let baseAddr = ctx.data else { return nil }
        let rgbaPtr = baseAddr.assumingMemoryBound(to: UInt8.self)
        var outPtr: UnsafeMutablePointer<UInt8>?
        let outSize = WebPEncodeRGBA(rgbaPtr, Int32(w), Int32(h), Int32(bytesPerRow), quality, &outPtr)
        guard outSize > 0, let validOut = outPtr else {
            if let ptr = outPtr { WebPFree(ptr) }
            return nil
        }
        defer { WebPFree(validOut) }
        return Data(bytes: validOut, count: outSize)
    }
    #endif

    private func binarySearchFit(maxBytes: Int, minQ: Double, maxQ: Double, steps: Int = 5, encode: (Double) -> Data?) -> Data? {
        var lo = minQ
        var hi = maxQ
        var bestFit: Data?
        for _ in 0..<steps {
            let mid = (lo + hi) * 0.5
            guard let d = encode(mid) else { break }
            if d.count <= maxBytes {
                bestFit = d
                lo = mid
            } else {
                hi = mid
            }
        }
        return bestFit
    }

    private func prepareOptimizedImageData(from image: UIImage, maxBytes: Int) -> (data: Data, ext: String, mime: String)? {
        for dim in [CGFloat(1920), CGFloat(1600), CGFloat(1280)] {
            guard let img = renderImage(image, maxDimension: dim) else { continue }
            #if canImport(libwebp)
            if let webp = binarySearchFit(maxBytes: maxBytes, minQ: 52.0, maxQ: 90.0, encode: { encodeWebP(img, quality: Float($0)) }) {
                return (webp, "webp", "image/webp")
            }
            #endif
            if let jpg = binarySearchFit(maxBytes: maxBytes, minQ: 0.50, maxQ: 0.90, encode: { encodeImageIOJPEG(img, quality: CGFloat($0)) }) {
                return (jpg, "jpg", "image/jpeg")
            }
        }
        if let fallbackImg = renderImage(image, maxDimension: 1280),
           let fallbackData = encodeImageIOJPEG(fallbackImg, quality: 0.68) ?? fallbackImg.jpegData(compressionQuality: 0.68) {
            return (fallbackData, "jpg", "image/jpeg")
        }
        return nil
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        let picked = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage)
        if picked != nil {
            isPastingImage = true
        }
        picker.dismiss(animated: true) { [weak self] in
            guard let self = self, let image = picked else {
                self?.isPastingImage = false
                return
            }
            self.pasteImageToGemini(image)
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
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
        if isQuickBarExpanded {
            setQuickBarVisible(false)
        }
        guard presentedViewController == nil else { return }
        let sheet = UIAlertController(title: "Gemini", message: "Mẹo: Lắc máy hoặc chạm 2 ngón 2 lần để mở menu này", preferredStyle: .actionSheet)

        sheet.addAction(UIAlertAction(title: "Chụp ảnh gửi Gemini", style: .default) { [weak self] _ in
            self?.presentNativeCamera()
        })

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
