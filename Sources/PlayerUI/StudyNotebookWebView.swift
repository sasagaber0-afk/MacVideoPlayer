import AppKit
import DesignSystem
import Domain
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?

    init(_ target: any WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

public struct StudyNotebookWebView: NSViewRepresentable {
    public let url: URL
    public let isDarkAppearance: Bool
    public let bottomContentInset: CGFloat
    public let initialHighlightsJSON: String
    public let activeHighlightColor: String
    public let isAutoHighlightEnabled: Bool
    public let clearHighlightsToken: Int
    public let onSeek: @MainActor (Double) -> Void
    public let onInputFocusChange: @MainActor (Bool) -> Void
    public let onFinishLoad: @MainActor (Bool) -> Void
    public let onHighlightsChanged: @MainActor (String) -> Void

    public init(
        url: URL,
        isDarkAppearance: Bool,
        bottomContentInset: CGFloat,
        initialHighlightsJSON: String = "[]",
        activeHighlightColor: String = "yellow",
        isAutoHighlightEnabled: Bool = false,
        clearHighlightsToken: Int = 0,
        onSeek: @escaping @MainActor (Double) -> Void,
        onInputFocusChange: @escaping @MainActor (Bool) -> Void,
        onFinishLoad: @escaping @MainActor (Bool) -> Void = { _ in },
        onHighlightsChanged: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        self.url = url
        self.isDarkAppearance = isDarkAppearance
        self.bottomContentInset = bottomContentInset
        self.initialHighlightsJSON = initialHighlightsJSON
        self.activeHighlightColor = activeHighlightColor
        self.isAutoHighlightEnabled = isAutoHighlightEnabled
        self.clearHighlightsToken = clearHighlightsToken
        self.onSeek = onSeek
        self.onInputFocusChange = onInputFocusChange
        self.onFinishLoad = onFinishLoad
        self.onHighlightsChanged = onHighlightsChanged
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(
            onSeek: onSeek,
            onInputFocusChange: onInputFocusChange,
            onFinishLoad: onFinishLoad,
            onHighlightsChanged: onHighlightsChanged
        )
    }

    public func makeNSView(context: Context) -> WKWebView {
        let contentController = WKUserContentController()
        let coordinator = context.coordinator
        coordinator.seekHandler = WeakScriptMessageHandler(coordinator)
        coordinator.focusHandler = WeakScriptMessageHandler(coordinator)
        coordinator.highlightsHandler = WeakScriptMessageHandler(coordinator)
        if let seekHandler = coordinator.seekHandler {
            contentController.add(seekHandler, name: "mvpSeek")
        }
        if let focusHandler = coordinator.focusHandler {
            contentController.add(focusHandler, name: "mvpInputFocus")
        }
        if let highlightsHandler = coordinator.highlightsHandler {
            contentController.add(highlightsHandler, name: "mvpHighlights")
        }

        let scriptSource = Self.buildInjectionScript(
            isDark: isDarkAppearance,
            bottomPaddingPx: Int(max(0, bottomContentInset.rounded())),
            initialHighlightsJSON: initialHighlightsJSON,
            activeColor: activeHighlightColor,
            autoHighlight: isAutoHighlightEnabled
        )
        let userScript = WKUserScript(
            source: scriptSource,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        contentController.addUserScript(userScript)

        let config = WKWebViewConfiguration()
        config.userContentController = contentController

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = coordinator
        webView.setValue(false, forKey: "drawsBackground")

        coordinator.loadedURL = url
        coordinator.lastDarkAppearance = isDarkAppearance
        coordinator.lastBottomInset = bottomContentInset
        coordinator.lastHighlightColor = activeHighlightColor
        coordinator.lastAutoHighlight = isAutoHighlightEnabled
        coordinator.lastClearToken = clearHighlightsToken
        webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        return webView
    }

    public func updateNSView(_ nsView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSeek = onSeek
        coordinator.onInputFocusChange = onInputFocusChange
        coordinator.onFinishLoad = onFinishLoad
        coordinator.onHighlightsChanged = onHighlightsChanged

        if coordinator.loadedURL != url {
            let cc = nsView.configuration.userContentController
            cc.removeAllUserScripts()
            let scriptSource = Self.buildInjectionScript(
                isDark: isDarkAppearance,
                bottomPaddingPx: Int(max(0, bottomContentInset.rounded())),
                initialHighlightsJSON: initialHighlightsJSON,
                activeColor: activeHighlightColor,
                autoHighlight: isAutoHighlightEnabled
            )
            cc.addUserScript(WKUserScript(source: scriptSource, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            coordinator.loadedURL = url
            coordinator.lastDarkAppearance = isDarkAppearance
            coordinator.lastBottomInset = bottomContentInset
            coordinator.lastHighlightColor = activeHighlightColor
            coordinator.lastAutoHighlight = isAutoHighlightEnabled
            coordinator.lastClearToken = clearHighlightsToken
            nsView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            return
        }

        if coordinator.lastDarkAppearance != isDarkAppearance {
            coordinator.lastDarkAppearance = isDarkAppearance
            let theme = isDarkAppearance ? "dark" : ""
            nsView.evaluateJavaScript(
                "document.documentElement && document.documentElement.setAttribute('data-theme', '\(theme)');",
                completionHandler: nil
            )
        }

        if abs(coordinator.lastBottomInset - bottomContentInset) > 0.5 {
            coordinator.lastBottomInset = bottomContentInset
            let px = Int(max(0, bottomContentInset.rounded()))
            nsView.evaluateJavaScript(
                "if (document.body) { document.body.style.setProperty('padding-bottom', '\(px)px', 'important'); }",
                completionHandler: nil
            )
        }

        if coordinator.lastHighlightColor != activeHighlightColor {
            coordinator.lastHighlightColor = activeHighlightColor
            let safeColor = Self.sanitizeColor(activeHighlightColor)
            nsView.evaluateJavaScript("window.__mvpHighlightColor = '\(safeColor)';", completionHandler: nil)
        }

        if coordinator.lastAutoHighlight != isAutoHighlightEnabled {
            coordinator.lastAutoHighlight = isAutoHighlightEnabled
            let flag = isAutoHighlightEnabled ? "true" : "false"
            nsView.evaluateJavaScript("window.__mvpAutoHighlight = \(flag);", completionHandler: nil)
        }

        if coordinator.lastClearToken != clearHighlightsToken {
            coordinator.lastClearToken = clearHighlightsToken
            nsView.evaluateJavaScript("window.__mvpClearHighlights && window.__mvpClearHighlights();", completionHandler: nil)
        }
    }

    public static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        let cc = nsView.configuration.userContentController
        cc.removeScriptMessageHandler(forName: "mvpSeek")
        cc.removeScriptMessageHandler(forName: "mvpInputFocus")
        cc.removeScriptMessageHandler(forName: "mvpHighlights")
        cc.removeAllUserScripts()
        nsView.navigationDelegate = nil
        nsView.stopLoading()
        coordinator.seekHandler = nil
        coordinator.focusHandler = nil
        coordinator.highlightsHandler = nil
        let notify = coordinator.onInputFocusChange
        if Thread.isMainThread {
            MainActor.assumeIsolated { notify(false) }
        } else {
            Task { @MainActor in notify(false) }
        }
    }

    private static func sanitizeColor(_ raw: String) -> String {
        switch raw {
        case "yellow", "green", "pink", "blue": return raw
        default: return "yellow"
        }
    }

    private static func safeJSONLiteral(_ json: String) -> String {
        guard let data = json.data(using: .utf8),
              (try? JSONSerialization.jsonObject(with: data)) != nil else {
            return "[]"
        }
        return json
    }

    private static func buildInjectionScript(
        isDark: Bool,
        bottomPaddingPx: Int,
        initialHighlightsJSON: String,
        activeColor: String,
        autoHighlight: Bool
    ) -> String {
        let theme = isDark ? "dark" : ""
        let safeColor = sanitizeColor(activeColor)
        let safeJSON = safeJSONLiteral(initialHighlightsJSON)
        let autoFlag = autoHighlight ? "true" : "false"
        return """
        (function() {
          try {
            var oldStyle = document.getElementById('mvp-notebook-overrides');
            if (oldStyle && oldStyle.parentNode) oldStyle.parentNode.removeChild(oldStyle);
            var style = document.createElement('style');
            style.id = 'mvp-notebook-overrides';
            style.textContent = [
              '.audio-bar { display: none !important; }',
              'body { padding-bottom: \(bottomPaddingPx)px !important; }',
              'mark.mvp-hl { border-radius: 3px; padding: 0 2px; cursor: pointer; color: inherit; transition: filter 0.12s ease; }',
              'mark.mvp-hl:hover { filter: brightness(0.93); }',
              'mark.mvp-hl[data-hl="yellow"] { background: rgba(254, 240, 138, 0.85); }',
              'mark.mvp-hl[data-hl="green"]  { background: rgba(187, 247, 208, 0.85); }',
              'mark.mvp-hl[data-hl="pink"]   { background: rgba(251, 207, 232, 0.85); }',
              'mark.mvp-hl[data-hl="blue"]   { background: rgba(186, 230, 253, 0.85); }',
              '[data-theme="dark"] mark.mvp-hl[data-hl="yellow"] { background: rgba(202, 138, 4, 0.45); color: #fef9c3; }',
              '[data-theme="dark"] mark.mvp-hl[data-hl="green"]  { background: rgba(22, 163, 74, 0.45); color: #dcfce7; }',
              '[data-theme="dark"] mark.mvp-hl[data-hl="pink"]   { background: rgba(219, 39, 119, 0.45); color: #fce7f3; }',
              '[data-theme="dark"] mark.mvp-hl[data-hl="blue"]   { background: rgba(2, 132, 199, 0.45); color: #e0f2fe; }',
              '#mvp-hl-toolbar { position: fixed; z-index: 99999; display: none; align-items: center; gap: 6px; padding: 5px 8px; border-radius: 999px; background: rgba(255,255,255,0.96); border: 1px solid rgba(0,0,0,0.14); box-shadow: 0 8px 24px rgba(0,0,0,0.18); backdrop-filter: blur(12px); }',
              '[data-theme="dark"] #mvp-hl-toolbar { background: rgba(30,32,38,0.96); border-color: rgba(255,255,255,0.18); }',
              '#mvp-hl-toolbar button.swatch { width: 18px; height: 18px; border-radius: 50%; border: 1px solid rgba(0,0,0,0.18); cursor: pointer; padding: 0; }',
              '#mvp-hl-toolbar button.swatch[data-c="yellow"] { background: #fde047; }',
              '#mvp-hl-toolbar button.swatch[data-c="green"]  { background: #86efac; }',
              '#mvp-hl-toolbar button.swatch[data-c="pink"]   { background: #f9a8d4; }',
              '#mvp-hl-toolbar button.swatch[data-c="blue"]   { background: #7dd3fc; }',
              '#mvp-hl-toolbar button.rm { border: none; background: transparent; color: #ef4444; font-weight: 700; font-size: 13px; cursor: pointer; padding: 0 4px; display: none; }'
            ].join('\\n');
            (document.head || document.documentElement).appendChild(style);

            document.querySelectorAll('audio').forEach(function(a) {
              try { a.pause(); } catch (e) {}
            });

            if (document.documentElement) {
              document.documentElement.setAttribute('data-theme', '\(theme)');
            }

            window.seekTo = function(sec) {
              var n = Number(sec);
              if (isFinite(n) && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mvpSeek) {
                window.webkit.messageHandlers.mvpSeek.postMessage(n);
              }
            };

            var notifyFocus = function() {
              try {
                var el = document.activeElement;
                var isEditing = false;
                if (el) {
                  var tag = (el.tagName || '').toUpperCase();
                  isEditing = (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || Boolean(el.isContentEditable));
                }
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mvpInputFocus) {
                  window.webkit.messageHandlers.mvpInputFocus.postMessage(isEditing);
                }
              } catch (e) {}
            };
            document.addEventListener('focusin', notifyFocus, true);
            document.addEventListener('focusout', function() { setTimeout(notifyFocus, 0); }, true);
            window.addEventListener('blur', function() {
              try {
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mvpInputFocus) {
                  window.webkit.messageHandlers.mvpInputFocus.postMessage(false);
                }
              } catch (e) {}
            });

            // ---- Persistent Highlighter Engine ----
            window.__mvpHighlightColor = '\(safeColor)';
            window.__mvpAutoHighlight = \(autoFlag);
            var rootEl = document.getElementById('content') || document.body;
            var savedItems = [];
            try { savedItems = \(safeJSON); if (!Array.isArray(savedItems)) savedItems = []; } catch (e) { savedItems = []; }

            function postHighlights() {
              try {
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mvpHighlights) {
                  window.webkit.messageHandlers.mvpHighlights.postMessage(JSON.stringify(savedItems));
                }
              } catch (e) {}
            }

            function getTextOffset(container, node, offset) {
              var r = document.createRange();
              r.setStart(container, 0);
              r.setEnd(node, offset);
              return r.toString().length;
            }

            function wrapRangeByOffsets(container, startOff, endOff, color, id) {
              if (!container || endOff <= startOff) return;
              var walker = document.createTreeWalker(container, NodeFilter.SHOW_TEXT, null);
              var pos = 0;
              var nodes = [];
              var n;
              while ((n = walker.nextNode())) {
                var len = n.nodeValue.length;
                if (len === 0) continue;
                var nStart = pos;
                var nEnd = pos + len;
                if (nEnd > startOff && nStart < endOff) {
                  nodes.push({ node: n, s: Math.max(0, startOff - nStart), e: Math.min(len, endOff - nStart) });
                }
                pos = nEnd;
                if (pos >= endOff) break;
              }
              for (var i = nodes.length - 1; i >= 0; i--) {
                var item = nodes[i];
                var p = item.node.parentNode;
                if (!p) continue;
                var tag = (p.tagName || '').toUpperCase();
                if (tag === 'SCRIPT' || tag === 'STYLE' || tag === 'INPUT' || tag === 'TEXTAREA') continue;
                var sub = document.createRange();
                sub.setStart(item.node, item.s);
                sub.setEnd(item.node, item.e);
                var mark = document.createElement('mark');
                mark.className = 'mvp-hl';
                mark.setAttribute('data-hl', color || 'yellow');
                mark.setAttribute('data-hl-id', id);
                try {
                  sub.surroundContents(mark);
                } catch (err) {
                  var frag = sub.extractContents();
                  mark.appendChild(frag);
                  sub.insertNode(mark);
                }
              }
            }

            function unwrapMarkById(id) {
              document.querySelectorAll('mark.mvp-hl[data-hl-id="' + id + '"]').forEach(function(m) {
                var parent = m.parentNode;
                while (m.firstChild) parent.insertBefore(m.firstChild, m);
                parent.removeChild(m);
                if (parent.normalize) parent.normalize();
              });
            }

            savedItems.forEach(function(it) {
              if (it && typeof it.start === 'number' && typeof it.end === 'number' && it.end > it.start) {
                wrapRangeByOffsets(rootEl, it.start, it.end, it.color || 'yellow', it.id || ('hl_' + Date.now() + '_' + Math.random().toString(36).slice(2, 7)));
              }
            });

            window.__mvpClearHighlights = function() {
              document.querySelectorAll('mark.mvp-hl').forEach(function(m) {
                var parent = m.parentNode;
                while (m.firstChild) parent.insertBefore(m.firstChild, m);
                parent.removeChild(m);
                if (parent.normalize) parent.normalize();
              });
              savedItems = [];
              hideToolbar();
            };

            var existingBar = document.getElementById('mvp-hl-toolbar');
            if (existingBar && existingBar.parentNode) existingBar.parentNode.removeChild(existingBar);
            var bar = document.createElement('div');
            bar.id = 'mvp-hl-toolbar';
            ['yellow', 'green', 'pink', 'blue'].forEach(function(c) {
              var b = document.createElement('button');
              b.type = 'button';
              b.className = 'swatch';
              b.setAttribute('data-c', c);
              b.title = 'Highlight ' + c;
              b.addEventListener('mousedown', function(e) {
                e.preventDefault();
                e.stopPropagation();
                if (activeMarkId) {
                  document.querySelectorAll('mark.mvp-hl[data-hl-id="' + activeMarkId + '"]').forEach(function(m) {
                    m.setAttribute('data-hl', c);
                  });
                  savedItems.forEach(function(it) { if (it.id === activeMarkId) it.color = c; });
                  postHighlights();
                  hideToolbar();
                } else {
                  applySelectionHighlight(c);
                }
              });
              bar.appendChild(b);
            });
            var rmBtn = document.createElement('button');
            rmBtn.type = 'button';
            rmBtn.className = 'rm';
            rmBtn.textContent = '✕';
            rmBtn.title = 'Remove highlight';
            rmBtn.addEventListener('mousedown', function(e) {
              e.preventDefault();
              e.stopPropagation();
              if (activeMarkId) {
                unwrapMarkById(activeMarkId);
                savedItems = savedItems.filter(function(it) { return it.id !== activeMarkId; });
                postHighlights();
              }
              hideToolbar();
            });
            bar.appendChild(rmBtn);
            document.body.appendChild(bar);

            var activeMarkId = null;
            var pendingRange = null;

            function hideToolbar() {
              bar.style.display = 'none';
              activeMarkId = null;
              pendingRange = null;
              rmBtn.style.display = 'none';
            }

            function showToolbarAt(rect, isExisting) {
              rmBtn.style.display = isExisting ? 'inline-block' : 'none';
              bar.style.display = 'flex';
              var bw = bar.offsetWidth || 120;
              var bh = bar.offsetHeight || 30;
              var left = Math.max(8, Math.min(window.innerWidth - bw - 8, rect.left + rect.width / 2 - bw / 2));
              var top = Math.max(8, rect.top - bh - 8);
              if (top < 12) top = rect.bottom + 8;
              bar.style.left = left + 'px';
              bar.style.top = top + 'px';
            }

            function applySelectionHighlight(color) {
              var range = pendingRange;
              if (!range) {
                var sel = window.getSelection();
                if (sel && sel.rangeCount > 0 && !sel.isCollapsed) range = sel.getRangeAt(0);
              }
              if (!range || !rootEl.contains(range.commonAncestorContainer)) { hideToolbar(); return; }
              var startOff = getTextOffset(rootEl, range.startContainer, range.startOffset);
              var endOff = getTextOffset(rootEl, range.endContainer, range.endOffset);
              if (endOff <= startOff) { hideToolbar(); return; }
              var id = 'hl_' + Date.now() + '_' + Math.random().toString(36).slice(2, 7);
              wrapRangeByOffsets(rootEl, startOff, endOff, color, id);
              savedItems.push({ id: id, start: startOff, end: endOff, color: color });
              postHighlights();
              var sel2 = window.getSelection();
              if (sel2) sel2.removeAllRanges();
              hideToolbar();
            }

            document.addEventListener('mouseup', function(e) {
              if (bar.contains(e.target)) return;
              setTimeout(function() {
                var sel = window.getSelection();
                if (sel && sel.rangeCount > 0 && !sel.isCollapsed) {
                  var r = sel.getRangeAt(0);
                  if (rootEl.contains(r.commonAncestorContainer) && r.toString().trim().length > 0) {
                    if (window.__mvpAutoHighlight) {
                      pendingRange = r.cloneRange();
                      applySelectionHighlight(window.__mvpHighlightColor || 'yellow');
                    } else {
                      activeMarkId = null;
                      pendingRange = r.cloneRange();
                      showToolbarAt(r.getBoundingClientRect(), false);
                    }
                    return;
                  }
                }
                var mark = e.target && e.target.closest ? e.target.closest('mark.mvp-hl') : null;
                if (mark) {
                  activeMarkId = mark.getAttribute('data-hl-id');
                  pendingRange = null;
                  showToolbarAt(mark.getBoundingClientRect(), true);
                  return;
                }
                hideToolbar();
              }, 10);
            });

            document.addEventListener('scroll', hideToolbar, true);
          } catch (e) {}
        })();
        """
    }

    public final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var onSeek: @MainActor (Double) -> Void
        var onInputFocusChange: @MainActor (Bool) -> Void
        var onFinishLoad: @MainActor (Bool) -> Void
        var onHighlightsChanged: @MainActor (String) -> Void
        var loadedURL: URL?
        var lastDarkAppearance: Bool?
        var lastBottomInset: CGFloat = 0
        var lastHighlightColor: String = "yellow"
        var lastAutoHighlight: Bool = false
        var lastClearToken: Int = 0
        fileprivate var seekHandler: WeakScriptMessageHandler?
        fileprivate var focusHandler: WeakScriptMessageHandler?
        fileprivate var highlightsHandler: WeakScriptMessageHandler?

        init(
            onSeek: @escaping @MainActor (Double) -> Void,
            onInputFocusChange: @escaping @MainActor (Bool) -> Void,
            onFinishLoad: @escaping @MainActor (Bool) -> Void,
            onHighlightsChanged: @escaping @MainActor (String) -> Void
        ) {
            self.onSeek = onSeek
            self.onInputFocusChange = onInputFocusChange
            self.onFinishLoad = onFinishLoad
            self.onHighlightsChanged = onHighlightsChanged
        }

        public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let callback = onFinishLoad
            Task { @MainActor in callback(true) }
        }

        public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            fputs("StudyNotebookWebView didFail: \(error)\n", stderr)
            let callback = onFinishLoad
            Task { @MainActor in callback(true) }
        }

        public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            fputs("StudyNotebookWebView didFailProvisionalNavigation: \(error)\n", stderr)
            let callback = onFinishLoad
            Task { @MainActor in callback(true) }
        }

        public func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            switch message.name {
            case "mvpSeek":
                let sec: Double?
                if let num = message.body as? NSNumber {
                    sec = num.doubleValue
                } else if let dbl = message.body as? Double {
                    sec = dbl
                } else if let str = message.body as? String {
                    sec = Double(str)
                } else {
                    sec = nil
                }
                guard let sec, sec.isFinite else { return }
                let callback = onSeek
                Task { @MainActor in
                    callback(sec)
                }
            case "mvpInputFocus":
                let isFocused: Bool
                if let b = message.body as? Bool {
                    isFocused = b
                } else if let n = message.body as? NSNumber {
                    isFocused = n.boolValue
                } else {
                    isFocused = false
                }
                let callback = onInputFocusChange
                Task { @MainActor in
                    callback(isFocused)
                }
            case "mvpHighlights":
                guard let json = message.body as? String else { return }
                let callback = onHighlightsChanged
                Task { @MainActor in
                    callback(json)
                }
            default:
                break
            }
        }
    }
}

public struct StudyNotebookContainerView: View {
    @ObservedObject public var viewModel: PlayerViewModel
    public let isFullWindow: Bool
    public let onOpenNotebookPanel: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isDropTargeted = false

    public init(
        viewModel: PlayerViewModel,
        isFullWindow: Bool,
        onOpenNotebookPanel: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.isFullWindow = isFullWindow
        self.onOpenNotebookPanel = onOpenNotebookPanel
    }

    private var effectiveIsDark: Bool {
        switch viewModel.preferences.appearance {
        case .system: return colorScheme == .dark
        case .dark, .oled: return true
        case .light: return false
        }
    }

    private var shouldShowHeaderBar: Bool {
        guard isFullWindow else { return true }
        return viewModel.controlsVisibilityState != .explicitlyHidden
            && viewModel.layoutMode != .theater
            && viewModel.layoutMode != .minimal
    }

    private var activeHighlightSwiftColor: Color {
        switch viewModel.notebookHighlightColor {
        case "green": return .green
        case "pink": return .pink
        case "blue": return .blue
        default: return .yellow
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            if shouldShowHeaderBar {
                headerBar
                Divider()
            }
            contentArea
        }
        .background(effectiveIsDark ? Color(red: 0.07, green: 0.08, blue: 0.10) : Color(nsColor: .windowBackgroundColor))
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedNotebook(providers)
        }
        .accessibilityIdentifier(isFullWindow ? "notebook.fullWindow" : "notebook.sidebar")
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "book.pages.fill")
                .foregroundStyle(.secondary)
            Text(viewModel.activeNotebookURL?.deletingPathExtension().lastPathComponent ?? "Interactive Notebook")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 6)

            if let nbURL = viewModel.activeNotebookURL {
                Button {
                    viewModel.isNotebookAutoHighlightEnabled.toggle()
                } label: {
                    Image(systemName: "highlighter")
                        .foregroundStyle(viewModel.isNotebookAutoHighlightEnabled ? activeHighlightSwiftColor : .primary)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(viewModel.isNotebookAutoHighlightEnabled ? activeHighlightSwiftColor : nil)
                .help(viewModel.isNotebookAutoHighlightEnabled ? "Highlighter Pen ON (drag to highlight)" : "Highlighter Pen OFF (select text to highlight)")
                .accessibilityIdentifier("notebook.highlighterToggle")

                Menu {
                    ForEach([("yellow", "Yellow"), ("green", "Green"), ("pink", "Pink"), ("blue", "Blue")], id: \.0) { pair in
                        Button {
                            viewModel.notebookHighlightColor = pair.0
                            viewModel.isNotebookAutoHighlightEnabled = true
                        } label: {
                            if viewModel.notebookHighlightColor == pair.0 {
                                Label(pair.1, systemImage: "checkmark")
                            } else {
                                Text(pair.1)
                            }
                        }
                    }
                    Divider()
                    Button("Clear All Highlights in This Notebook", role: .destructive) {
                        viewModel.clearNotebookHighlights(for: nbURL)
                    }
                } label: {
                    Circle()
                        .fill(activeHighlightSwiftColor)
                        .frame(width: 11, height: 11)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.7))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Highlight Color & Clear")
                .accessibilityIdentifier("notebook.highlighterColor")
            }

            Button {
                onOpenNotebookPanel()
            } label: {
                Label(viewModel.activeNotebookURL == nil ? "Open Notebook…" : "Open…", systemImage: "folder")
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Open an interactive HTML lecture notebook")
            .accessibilityIdentifier("notebook.open")

            Button {
                viewModel.toggleNotebookFullWindow()
            } label: {
                Image(systemName: isFullWindow ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(isFullWindow ? "Return Notebook to Sidebar (N)" : "Expand Notebook to Full Window (N)")
            .accessibilityLabel(isFullWindow ? "Return Notebook to Sidebar" : "Expand Notebook to Full Window")
            .accessibilityIdentifier("notebook.toggleMode")

            if isFullWindow {
                Button {
                    viewModel.isNotebookFullWindow = false
                    viewModel.isNotebookTextInputFocused = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close Full-Window Notebook")
                .accessibilityLabel("Close Full-Window Notebook")
                .accessibilityIdentifier("notebook.closeFullWindow")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial)
    }

    @ViewBuilder
    private var contentArea: some View {
        if let notebookURL = viewModel.activeNotebookURL {
            StudyNotebookWebView(
                url: notebookURL,
                isDarkAppearance: effectiveIsDark,
                bottomContentInset: isFullWindow ? 120 : 24,
                initialHighlightsJSON: viewModel.loadNotebookHighlightsJSON(for: notebookURL),
                activeHighlightColor: viewModel.notebookHighlightColor,
                isAutoHighlightEnabled: viewModel.isNotebookAutoHighlightEnabled,
                clearHighlightsToken: viewModel.notebookHighlightsClearToken,
                onSeek: { [weak viewModel] sec in
                    guard let viewModel else { return }
                    Task { @MainActor in
                        await viewModel.seekFromNotebook(seconds: sec)
                    }
                },
                onInputFocusChange: { [weak viewModel] focused in
                    viewModel?.isNotebookTextInputFocused = focused
                },
                onFinishLoad: { [weak viewModel] loaded in
                    viewModel?.isNotebookLoaded = loaded
                },
                onHighlightsChanged: { [weak viewModel] json in
                    viewModel?.saveNotebookHighlightsJSON(json, for: notebookURL)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label("No Interactive Notebook Loaded", systemImage: "book.pages")
            } description: {
                Text("Open an illustrated .html lecture notebook or drag and drop one here to jump directly to timestamps in MacVideoPlayer.")
            } actions: {
                Button("Open Notebook…", action: onOpenNotebookPanel)
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(20)
        }
    }

    private func handleDroppedNotebook(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        Task { @MainActor in
            for provider in fileProviders {
                let url: URL? = await withCheckedContinuation { continuation in
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        if let data = item as? Data,
                           let parsed = URL(dataRepresentation: data, relativeTo: nil) {
                            continuation.resume(returning: parsed)
                        } else if let direct = item as? URL {
                            continuation.resume(returning: direct)
                        } else {
                            continuation.resume(returning: nil)
                        }
                    }
                }
                if let url, PlayerViewModel.notebookExtensions.contains(url.pathExtension.lowercased()) {
                    viewModel.openNotebook(url: url, openFullWindow: isFullWindow)
                    break
                }
            }
        }
        return true
    }
}
