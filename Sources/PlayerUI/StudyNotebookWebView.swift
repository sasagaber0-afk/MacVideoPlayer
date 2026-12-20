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
    public let syncRequestToken: Int
    public let syncTargetSeconds: Double
    public let onSeek: @MainActor (Double) -> Void
    public let onInputFocusChange: @MainActor (Bool) -> Void
    public let onFinishLoad: @MainActor (Bool) -> Void

    public init(
        url: URL,
        isDarkAppearance: Bool,
        bottomContentInset: CGFloat,
        syncRequestToken: Int = 0,
        syncTargetSeconds: Double = 0,
        onSeek: @escaping @MainActor (Double) -> Void,
        onInputFocusChange: @escaping @MainActor (Bool) -> Void,
        onFinishLoad: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.url = url
        self.isDarkAppearance = isDarkAppearance
        self.bottomContentInset = bottomContentInset
        self.syncRequestToken = syncRequestToken
        self.syncTargetSeconds = syncTargetSeconds
        self.onSeek = onSeek
        self.onInputFocusChange = onInputFocusChange
        self.onFinishLoad = onFinishLoad
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(onSeek: onSeek, onInputFocusChange: onInputFocusChange, onFinishLoad: onFinishLoad)
    }

    public func makeNSView(context: Context) -> WKWebView {
        let contentController = WKUserContentController()
        let coordinator = context.coordinator
        coordinator.seekHandler = WeakScriptMessageHandler(coordinator)
        coordinator.focusHandler = WeakScriptMessageHandler(coordinator)
        if let seekHandler = coordinator.seekHandler {
            contentController.add(seekHandler, name: "mvpSeek")
        }
        if let focusHandler = coordinator.focusHandler {
            contentController.add(focusHandler, name: "mvpInputFocus")
        }

        let scriptSource = Self.buildInjectionScript(
            isDark: isDarkAppearance,
            bottomPaddingPx: Int(max(0, bottomContentInset.rounded()))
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
        webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        return webView
    }

    public func updateNSView(_ nsView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSeek = onSeek
        coordinator.onInputFocusChange = onInputFocusChange
        coordinator.onFinishLoad = onFinishLoad

        if coordinator.loadedURL != url {
            coordinator.loadedURL = url
            coordinator.lastDarkAppearance = isDarkAppearance
            coordinator.lastBottomInset = bottomContentInset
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

        if coordinator.lastSyncToken != syncRequestToken {
            coordinator.lastSyncToken = syncRequestToken
            let sec = syncTargetSeconds.isFinite ? max(0, syncTargetSeconds) : 0
            nsView.evaluateJavaScript(
                "if (window.__mvpSyncToTime) { window.__mvpSyncToTime(\(sec)); }",
                completionHandler: nil
            )
        }
    }

    public static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        let cc = nsView.configuration.userContentController
        cc.removeScriptMessageHandler(forName: "mvpSeek")
        cc.removeScriptMessageHandler(forName: "mvpInputFocus")
        cc.removeAllUserScripts()
        nsView.navigationDelegate = nil
        nsView.stopLoading()
        coordinator.seekHandler = nil
        coordinator.focusHandler = nil
        let notify = coordinator.onInputFocusChange
        if Thread.isMainThread {
            MainActor.assumeIsolated { notify(false) }
        } else {
            Task { @MainActor in notify(false) }
        }
    }

    private static func buildInjectionScript(isDark: Bool, bottomPaddingPx: Int) -> String {
        let theme = isDark ? "dark" : ""
        return """
        (function() {
          try {
            var oldStyle = document.getElementById('mvp-notebook-overrides');
            if (oldStyle && oldStyle.parentNode) oldStyle.parentNode.removeChild(oldStyle);
            var style = document.createElement('style');
            style.id = 'mvp-notebook-overrides';
            style.textContent = '.audio-bar { display: none !important; } body { padding-bottom: \(bottomPaddingPx)px !important; }';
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

            window.__mvpSyncToTime = function(sec) {
              try {
                var targetSec = Number(sec);
                if (!isFinite(targetSec)) targetSec = 0;
                var buttons = Array.prototype.slice.call(document.querySelectorAll('.ts-btn'));
                if (!buttons.length) return false;
                var entries = [];
                buttons.forEach(function(btn) {
                  var oc = btn.getAttribute('onclick') || '';
                  var m = oc.match(/seekTo\\((\\d+(?:\\.\\d+)?)\\)/);
                  if (m) {
                    entries.push({ btn: btn, sec: parseFloat(m[1]) });
                  }
                });
                if (!entries.length) return false;
                var chosen = entries[0];
                for (var i = 0; i < entries.length; i++) {
                  if (entries[i].sec <= targetSec) {
                    chosen = entries[i];
                  }
                }
                var container = chosen.btn.closest('h2, h3, h4, li, tr, p, blockquote') || chosen.btn;
                container.scrollIntoView({ behavior: 'smooth', block: 'center' });
                var prevOutline = container.style.outline;
                var prevBg = container.style.backgroundColor;
                var prevTransition = container.style.transition;
                container.style.transition = 'background-color 0.25s ease, outline-color 0.25s ease';
                container.style.outline = '2px solid #0284c7';
                container.style.backgroundColor = 'rgba(2, 132, 199, 0.16)';
                setTimeout(function() {
                  container.style.outline = prevOutline;
                  container.style.backgroundColor = prevBg;
                  container.style.transition = prevTransition;
                }, 1600);
                return true;
              } catch (e) {
                return false;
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
          } catch (e) {}
        })();
        """
    }

    public final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var onSeek: @MainActor (Double) -> Void
        var onInputFocusChange: @MainActor (Bool) -> Void
        var onFinishLoad: @MainActor (Bool) -> Void
        var loadedURL: URL?
        var lastDarkAppearance: Bool?
        var lastBottomInset: CGFloat = 0
        var lastSyncToken: Int = 0
        fileprivate var seekHandler: WeakScriptMessageHandler?
        fileprivate var focusHandler: WeakScriptMessageHandler?

        init(
            onSeek: @escaping @MainActor (Double) -> Void,
            onInputFocusChange: @escaping @MainActor (Bool) -> Void,
            onFinishLoad: @escaping @MainActor (Bool) -> Void
        ) {
            self.onSeek = onSeek
            self.onInputFocusChange = onInputFocusChange
            self.onFinishLoad = onFinishLoad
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
    @State private var syncRequestToken: Int = 0
    @State private var syncTargetSeconds: Double = 0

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

            Button {
                syncTargetSeconds = viewModel.state.currentTime
                syncRequestToken += 1
            } label: {
                Label("Sync", systemImage: "scope")
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.activeNotebookURL == nil)
            .help("Jump to current playback position in notebook")
            .accessibilityLabel("Sync Notebook to Current Playback Position")
            .accessibilityIdentifier("notebook.syncToCurrent")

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
            .help(isFullWindow ? "Return Notebook to Sidebar (⌥⌘E)" : "Expand Notebook to Full Window (⌥⌘E)")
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
                syncRequestToken: syncRequestToken,
                syncTargetSeconds: syncTargetSeconds,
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
