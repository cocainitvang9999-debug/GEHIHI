import UIKit
import WebKit
import PhotosUI
import UniformTypeIdentifiers

private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(_ delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

final class WebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, UIGestureRecognizerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate, PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
    private var webView: WKWebView!
    private var popupWebView: WKWebView?
    private var popupContainer: UIView?
    private var downloadDestinations: [ObjectIdentifier: URL] = [:]
    private var isDarkBackground: Bool?
    private var lastUploadDebugLog: String?
    private var lastUploadAlertTime: Date = .distantPast

    private let quickActionStack = UIStackView()
    private var quickActionButtons: [UIButton] = []
    private let quickActionToggleButton = UIButton(type: .system)
    private var isQuickBarExpanded = true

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

        // 1) Fix horizontal attachment carousel bị đẩy lệch trái trên iOS 15 WebKit (justify-content: center trên container overflow)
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

        // 2) Chặn cả <input type="file"> detached khỏi DOM + cầu nối Camera native Swift
        function fileNeedsCameraFix(f, hasCapture) {
          if (!f) return false;
          var name = f.name || '';
          return hasCapture || /^image(\\.[^.]*)?$/i.test(name) || !/\\.[a-z0-9]{2,5}$/i.test(name) ||
            !f.type || f.type === 'image/heic' || f.type === 'image/heif' ||
            f.type === 'application/octet-stream';
        }

        function normalizeCameraImage(f, idx) {
          if (!fileNeedsCameraFix(f, true) && (!f.type || f.type.indexOf('image/') !== 0)) {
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
              if (!base || /^image$/i.test(base)) base = 'photo-' + Date.now() + (idx ? ('-' + idx) : '');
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

        function runWithNormalizedFiles(input, onReady) {
          if (!input || !input.files || input.files.length === 0 || typeof DataTransfer === 'undefined') {
            return false;
          }
          var origFiles = Array.prototype.slice.call(input.files);
          var hasCap = input.hasAttribute('capture') || !!input.capture;
          var needs = origFiles.some(function(f) { return fileNeedsCameraFix(f, hasCap); });
          if (!needs) return false;
          if (input.__hePending) return true;
          input.__hePending = true;
          Promise.all(origFiles.map(function(f, idx) {
            return fileNeedsCameraFix(f, hasCap) ? normalizeCameraImage(f, idx) : Promise.resolve(f);
          })).then(function(fixed) {
            input.__hePending = false;
            try {
              var dt = new DataTransfer();
              fixed.forEach(function(rf) { dt.items.add(rf); });
              input.files = dt.files;
            } catch (err) {}
            input.__heBypass = true;
            setTimeout(function() { input.__heBypass = false; }, 0);
            if (typeof onReady === 'function') onReady();
          });
          return true;
        }

        var origInputClick = HTMLInputElement.prototype.click;
        HTMLInputElement.prototype.click = function() {
          if (this.type === 'file') {
            window.__geminiLastFileInput = this;
            if (typeof this.onchange === 'function' && !this.onchange.__heWrapped) {
              var origOnChange = this.onchange;
              var wrappedOnChange = function(ev) {
                var inp = this;
                if (inp.__heBypass) return origOnChange.call(this, ev);
                if (runWithNormalizedFiles(inp, function() {
                  inp.dispatchEvent(new Event('change', { bubbles: true }));
                })) {
                  if (ev && typeof ev.stopImmediatePropagation === 'function') ev.stopImmediatePropagation();
                  return;
                }
                return origOnChange.call(this, ev);
              };
              wrappedOnChange.__heWrapped = true;
              this.onchange = wrappedOnChange;
            }
            if ((this.hasAttribute('capture') || this.capture) &&
                window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.nativeCamera) {
              window.webkit.messageHandlers.nativeCamera.postMessage('open');
              return;
            }
          }
          return origInputClick.apply(this, arguments);
        };

        if (typeof WeakMap !== 'undefined') {
          var listenerMap = new WeakMap();
          var cancelMap = new WeakMap();
          var origAdd = EventTarget.prototype.addEventListener;
          var origRemove = EventTarget.prototype.removeEventListener;
          EventTarget.prototype.addEventListener = function(type, listener, options) {
            if (this instanceof HTMLInputElement && typeof listener === 'function') {
              if (type === 'change') {
                if (this.type === 'file') {
                  window.__geminiLastFileInput = this;
                }
                var wrapped = listenerMap.get(listener);
                if (!wrapped) {
                  wrapped = function(ev) {
                    var inp = this;
                    if (!inp || inp.type !== 'file' || inp.__heBypass) {
                      return listener.call(this, ev);
                    }
                    if (runWithNormalizedFiles(inp, function() {
                      inp.dispatchEvent(new Event('change', { bubbles: true }));
                    })) {
                      if (ev && typeof ev.stopImmediatePropagation === 'function') ev.stopImmediatePropagation();
                      return;
                    }
                    return listener.call(this, ev);
                  };
                  listenerMap.set(listener, wrapped);
                }
                return origAdd.call(this, type, wrapped, options);
              }
              if (type === 'cancel') {
                var wrappedCancel = cancelMap.get(listener);
                if (!wrappedCancel) {
                  wrappedCancel = function(ev) {
                    if (window.__geminiCameraHijack) {
                      if (ev && typeof ev.stopImmediatePropagation === 'function') ev.stopImmediatePropagation();
                      return;
                    }
                    return listener.call(this, ev);
                  };
                  cancelMap.set(listener, wrappedCancel);
                }
                return origAdd.call(this, type, wrappedCancel, options);
              }
            }
            return origAdd.call(this, type, listener, options);
          };
          EventTarget.prototype.removeEventListener = function(type, listener, options) {
            if (this instanceof HTMLInputElement && typeof listener === 'function') {
              if (type === 'change') {
                var wrapped = listenerMap.get(listener);
                if (wrapped) return origRemove.call(this, type, wrapped, options);
              } else if (type === 'cancel') {
                var wrappedCancel = cancelMap.get(listener);
                if (wrappedCancel) return origRemove.call(this, type, wrappedCancel, options);
              }
            }
            return origRemove.call(this, type, listener, options);
          };
        }

        document.addEventListener('click', function(e) {
          var t = e && e.target;
          if (!t) return;
          var fileInp = null;
          if (t.tagName === 'INPUT' && t.type === 'file') {
            fileInp = t;
          } else if (t.closest) {
            var lbl = t.closest('label');
            if (lbl && lbl.control && lbl.control.tagName === 'INPUT' && lbl.control.type === 'file') {
              fileInp = lbl.control;
            }
          }
          if (fileInp) {
            window.__geminiLastFileInput = fileInp;
            if ((fileInp.hasAttribute('capture') || fileInp.capture) &&
                window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.nativeCamera) {
              e.preventDefault();
              e.stopImmediatePropagation();
              window.webkit.messageHandlers.nativeCamera.postMessage('open');
            }
          }
        }, true);

        function recordAttachInfo(file, route) {
          try {
            window.__geminiLastAttachInfo = {
              name: (file && file.name) ? file.name : 'unknown',
              type: (file && file.type) ? file.type : 'none',
              size: (file && typeof file.size === 'number') ? file.size : -1,
              route: route || 'unknown',
              ts: Date.now()
            };
          } catch (e) {}
        }

        function reportUploadIssue(kind, detail) {
          try {
            var info = window.__geminiLastAttachInfo;
            if (!info || (Date.now() - info.ts) > 12000) return;
            var msg = kind + ' | ' + detail + ' | file=' + info.name + ' (' + info.type + ', ' + info.size + 'B, via=' + info.route + ')';
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.uploadDebug) {
              window.webkit.messageHandlers.uploadDebug.postMessage(msg);
            }
          } catch (e) {}
        }

        if (typeof window.fetch === 'function' && !window.fetch.__heObserved) {
          var origFetch = window.fetch;
          var wrappedFetch = function(input, init) {
            var reqUrl = (typeof input === 'string') ? input : ((input && input.url) ? input.url : '');
            return origFetch.apply(this, arguments).then(function(res) {
              if (res && res.status >= 400) {
                reportUploadIssue('HTTP ' + res.status, String(reqUrl).slice(0, 160));
              }
              return res;
            }, function(err) {
              reportUploadIssue('FETCH-ERR', ((err && err.message) ? err.message : String(err)) + ' @ ' + String(reqUrl).slice(0, 140));
              throw err;
            });
          };
          wrappedFetch.__heObserved = true;
          window.fetch = wrappedFetch;
        }

        if (typeof XMLHttpRequest !== 'undefined' && !XMLHttpRequest.prototype.__heObserved) {
          XMLHttpRequest.prototype.__heObserved = true;
          var origXhrOpen = XMLHttpRequest.prototype.open;
          var origXhrSend = XMLHttpRequest.prototype.send;
          XMLHttpRequest.prototype.open = function(method, url) {
            this.__heUrl = url ? String(url) : '';
            return origXhrOpen.apply(this, arguments);
          };
          XMLHttpRequest.prototype.send = function() {
            var xhr = this;
            if (!xhr.__heHooked) {
              xhr.__heHooked = true;
              xhr.addEventListener('load', function() {
                if (xhr.status >= 400) {
                  reportUploadIssue('XHR ' + xhr.status, String(xhr.__heUrl || '').slice(0, 160));
                }
              });
              xhr.addEventListener('error', function() {
                reportUploadIssue('XHR-ERR', String(xhr.__heUrl || '').slice(0, 160));
              });
            }
            return origXhrSend.apply(this, arguments);
          };
        }

        window.addEventListener('error', function(ev) {
          var msg = (ev && ev.message) ? ev.message : 'JS error';
          reportUploadIssue('JS-ERR', msg);
        });
        window.addEventListener('unhandledrejection', function(ev) {
          var r = ev && ev.reason;
          var msg = (r && r.message) ? r.message : String(r || 'rejection');
          reportUploadIssue('PROMISE-ERR', msg);
        });

        document.addEventListener('change', function(e) {
          var input = e && e.target;
          if (!input || input.tagName !== 'INPUT' || input.type !== 'file') return;
          if (input.files && input.files.length > 0 && !input.__heBypass) {
            recordAttachInfo(input.files[0], 'dom-change');
          }
          if (input.__heBypass) return;
          if (runWithNormalizedFiles(input, function() {
            if (input.files && input.files.length > 0) recordAttachInfo(input.files[0], 'dom-normalized');
            input.dispatchEvent(new Event('change', { bubbles: true }));
          })) {
            e.stopImmediatePropagation();
            e.preventDefault();
          }
        }, true);

        window.__geminiReceiveNativeFile = function(b64, filename, mimeType) {
          window.__geminiCameraHijack = false;
          try {
            var bin = atob(b64);
            var bytes = new Uint8Array(bin.length);
            for (var i = 0; i < bin.length; i++) {
              bytes[i] = bin.charCodeAt(i);
            }
            var safeName = filename || ('file-' + Date.now() + '.bin');
            var safeMime = mimeType || 'application/octet-stream';
            var file = new File([bytes], safeName, {
              type: safeMime,
              lastModified: Date.now()
            });
            var dt = new DataTransfer();
            dt.items.add(file);

            var inp = window.__geminiLastFileInput || document.querySelector('input[type="file"]');
            if (inp) {
              recordAttachInfo(file, 'native-input');
              inp.files = dt.files;
              inp.__heBypass = true;
              setTimeout(function() { inp.__heBypass = false; }, 0);
              inp.dispatchEvent(new Event('change', { bubbles: true }));
              window.__geminiLastFileInput = null;
              return 'input';
            }

            var composer = document.querySelector('.ql-editor[contenteditable="true"], [contenteditable="true"][role="textbox"], [contenteditable="true"], textarea');
            if (composer) {
              composer.focus();
              if (typeof ClipboardEvent !== 'undefined') {
                try {
                  recordAttachInfo(file, 'native-paste');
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
                } catch (pasteErr) {}
              }
              if (typeof DragEvent !== 'undefined') {
                recordAttachInfo(file, 'native-drop');
                var dropEv = new DragEvent('drop', {
                  bubbles: true,
                  cancelable: true,
                  dataTransfer: dt
                });
                if (!dropEv.dataTransfer || !dropEv.dataTransfer.files || dropEv.dataTransfer.files.length === 0) {
                  try { Object.defineProperty(dropEv, 'dataTransfer', { value: dt }); } catch (err) {}
                }
                composer.dispatchEvent(dropEv);
                return 'drop';
              }
            }
            return 'none';
          } catch (e) {
            return 'error';
          }
        };

        window.__geminiReceiveCameraPhoto = function(b64) {
          return window.__geminiReceiveNativeFile(b64, 'IMG_' + Date.now() + '.jpg', 'image/jpeg');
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
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "nativeCamera")
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "uploadDebug")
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
            if picker.delegate !== self {
                webView.evaluateJavaScript("window.__geminiCameraHijack = true;", completionHandler: nil)
                picker.delegate?.imagePickerControllerDidCancel?(picker)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    self?.presentNativeCamera()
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
        config.userContentController.add(WeakScriptHandler(self), name: "nativeCamera")
        config.userContentController.add(WeakScriptHandler(self), name: "uploadDebug")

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

    // MARK: - Thanh nút nổi nhanh (Ảnh / Camera / Tệp / Menu / Thu gọn)

    private func makeCircleButton(symbol: String, diameter: CGFloat, label: String, action: Selector) -> UIButton {
        let btn = UIButton(type: .system)
        btn.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: diameter > 36 ? 16 : 13, weight: .medium)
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

        let photoBtn = makeCircleButton(symbol: "photo", diameter: 40, label: "Chọn ảnh", action: #selector(handleQuickPhotoTap))
        let camBtn = makeCircleButton(symbol: "camera", diameter: 40, label: "Chụp ảnh", action: #selector(handleQuickCameraTap))
        let fileBtn = makeCircleButton(symbol: "doc", diameter: 40, label: "Chọn tệp", action: #selector(handleQuickFileTap))
        let menuBtn = makeCircleButton(symbol: "ellipsis", diameter: 40, label: "Menu", action: #selector(openMenu))
        quickActionButtons = [photoBtn, camBtn, fileBtn, menuBtn]

        let toggleCfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        quickActionToggleButton.translatesAutoresizingMaskIntoConstraints = false
        quickActionToggleButton.setImage(UIImage(systemName: "xmark", withConfiguration: toggleCfg), for: .normal)
        quickActionToggleButton.accessibilityLabel = "Thu gọn thanh nhanh"
        quickActionToggleButton.layer.cornerRadius = 17
        quickActionToggleButton.layer.masksToBounds = false
        quickActionToggleButton.addTarget(self, action: #selector(toggleQuickActionBar), for: .touchUpInside)
        NSLayoutConstraint.activate([
            quickActionToggleButton.widthAnchor.constraint(equalToConstant: 34),
            quickActionToggleButton.heightAnchor.constraint(equalToConstant: 34)
        ])

        for btn in quickActionButtons {
            quickActionStack.addArrangedSubview(btn)
        }
        quickActionStack.addArrangedSubview(quickActionToggleButton)

        view.addSubview(quickActionStack)
        NSLayoutConstraint.activate([
            quickActionStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            quickActionStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -172)
        ])
    }

    @objc private func toggleQuickActionBar() {
        isQuickBarExpanded.toggle()
        let toggleCfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        let sym = isQuickBarExpanded ? "xmark" : "plus"
        quickActionToggleButton.setImage(UIImage(systemName: sym, withConfiguration: toggleCfg), for: .normal)
        quickActionToggleButton.accessibilityLabel = isQuickBarExpanded ? "Thu gọn thanh nhanh" : "Mở rộng thanh nhanh"

        UIView.animate(withDuration: 0.2, animations: {
            for btn in self.quickActionButtons {
                btn.isHidden = !self.isQuickBarExpanded
                btn.alpha = self.isQuickBarExpanded ? 1.0 : 0.0
            }
            self.quickActionStack.layoutIfNeeded()
        })
    }

    private func updateQuickActionBarAppearance() {
        let dark = isDarkBackground ?? (traitCollection.userInterfaceStyle == .dark)
        let bgColor = dark ? UIColor(red: 36/255, green: 37/255, blue: 40/255, alpha: 0.95) : UIColor.white
        let tintColor = dark
            ? UIColor(red: 227/255, green: 227/255, blue: 227/255, alpha: 1.0)
            : UIColor(red: 32/255, green: 33/255, blue: 36/255, alpha: 1.0)

        for btn in quickActionButtons + [quickActionToggleButton] {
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
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillHide),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
    }

    @objc private func handleKeyboardWillShow() {
        quickActionStack.isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.2) {
            self.quickActionStack.alpha = 0.0
        }
    }

    @objc private func handleKeyboardWillHide() {
        quickActionStack.isUserInteractionEnabled = true
        UIView.animate(withDuration: 0.2) {
            self.quickActionStack.alpha = 1.0
        }
    }

    @objc private func handleQuickPhotoTap() {
        presentNativePhotoLibrary()
    }

    @objc private func handleQuickCameraTap() {
        presentNativeCamera()
    }

    @objc private func handleQuickFileTap() {
        presentNativeDocumentPicker()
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

    // MARK: - Đồng bộ màu nền thanh trạng thái & Camera Native Bridge

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "nativeCamera" {
            DispatchQueue.main.async { [weak self] in
                self?.presentNativeCamera()
            }
            return
        }
        if message.name == "uploadDebug", let debugMsg = message.body as? String {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.lastUploadDebugLog = debugMsg
                let now = Date()
                if now.timeIntervalSince(self.lastUploadAlertTime) >= 5.0, self.presentedViewController == nil {
                    self.lastUploadAlertTime = now
                    let alert = UIAlertController(title: "Chi tiết lỗi tải ảnh", message: debugMsg, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "OK", style: .default))
                    self.present(alert, animated: true)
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

    private func sendNativeFileToWeb(data: Data, filename: String, mimeType: String) {
        let b64 = data.base64EncodedString()
        DispatchQueue.main.async { [weak self] in
            self?.webView.callAsyncJavaScript(
                "return window.__geminiReceiveNativeFile ? window.__geminiReceiveNativeFile(b64, name, mime) : 'missing';",
                arguments: ["b64": b64, "name": filename, "mime": mimeType],
                in: nil,
                in: .page,
                completionHandler: nil
            )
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
            DispatchQueue.global(qos: .userInitiated).async {
                guard let data = self.prepareJPEGData(from: image, maxDimension: 1600) else { return }
                let fname = "IMG_\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
                self.sendNativeFileToWeb(data: data, filename: fname, mimeType: "image/jpeg")
            }
        }
    }

    private func presentNativeDocumentPicker() {
        guard presentedViewController == nil else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            let maxBytes = 15 * 1024 * 1024
            if let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, fileSize > maxBytes {
                DispatchQueue.main.async {
                    guard self.presentedViewController == nil else { return }
                    let alert = UIAlertController(title: "Tệp quá lớn", message: "Vui lòng chọn tệp nhỏ hơn 15 MB.", preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "OK", style: .default))
                    self.present(alert, animated: true)
                }
                return
            }
            guard let data = try? Data(contentsOf: url) else { return }
            if data.count > maxBytes {
                DispatchQueue.main.async {
                    guard self.presentedViewController == nil else { return }
                    let alert = UIAlertController(title: "Tệp quá lớn", message: "Vui lòng chọn tệp nhỏ hơn 15 MB.", preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "OK", style: .default))
                    self.present(alert, animated: true)
                }
                return
            }
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            let fname = url.lastPathComponent.isEmpty ? "file-\(Int(Date().timeIntervalSince1970 * 1000))" : url.lastPathComponent
            self.sendNativeFileToWeb(data: data, filename: fname, mimeType: mime)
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

    private func prepareJPEGData(from image: UIImage, maxDimension: CGFloat) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let ratio = min(1.0, maxDimension / max(size.width, size.height))
        let targetSize = CGSize(width: floor(size.width * ratio), height: floor(size.height * ratio))

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let normalized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return normalized.jpegData(compressionQuality: 0.85)
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        let picked = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage)
        picker.dismiss(animated: true) { [weak self] in
            guard let self = self, let image = picked else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                guard let data = self.prepareJPEGData(from: image, maxDimension: 1600) else { return }
                let fname = "IMG_\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
                self.sendNativeFileToWeb(data: data, filename: fname, mimeType: "image/jpeg")
            }
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true) { [weak self] in
            self?.webView.evaluateJavaScript("window.__geminiCameraHijack = false;", completionHandler: nil)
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

        sheet.addAction(UIAlertAction(title: "Chụp ảnh gửi Gemini", style: .default) { [weak self] _ in
            self?.presentNativeCamera()
        })

        sheet.addAction(UIAlertAction(title: "Xem log lỗi upload", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let msg = self.lastUploadDebugLog ?? "Chưa ghi nhận lỗi upload nào."
            let alert = UIAlertController(title: "Log upload gần nhất", message: msg, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            self.present(alert, animated: true)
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
