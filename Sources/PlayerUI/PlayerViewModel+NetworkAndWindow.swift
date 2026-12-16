import Domain
import Foundation

@MainActor
public extension PlayerViewModel {
    func openNetworkStream(_ rawURL: String) async {
        switch NetworkURLValidator.validate(rawURL) {
        case let .failure(err):
            networkStatus = .failed(err.localizedDescription)
            lastErrorBanner = err.localizedDescription
            return
        case let .success(validated):
            isOpenURLSheetPresented = false
            if !recentStreamURLs.contains(validated.sanitizedDisplayString) {
                recentStreamURLs.insert(validated.sanitizedDisplayString, at: 0)
                if recentStreamURLs.count > 10 {
                    recentStreamURLs.removeLast(recentStreamURLs.count - 10)
                }
            }
            await openFiles(urls: [validated.url], replaceQueue: true)
        }
    }

    func retryCurrentStream(maxAttempts: Int = 3) async {
        guard let targetURL = lastRequestedStreamURL ?? state.media?.url, !targetURL.isFileURL else { return }
        networkRetryTask?.cancel()
        networkRetryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for attempt in 1...max(1, maxAttempts) {
                guard !Task.isCancelled, self.lastRequestedStreamURL == targetURL else { return }
                self.networkStatus = .reconnecting(attempt: attempt, maxAttempts: maxAttempts)
                await self.openFiles(urls: [targetURL], replaceQueue: true)
                guard !Task.isCancelled, self.lastRequestedStreamURL == targetURL else { return }
                if case .streaming = self.networkStatus {
                    return
                }
                if attempt < maxAttempts {
                    try? await Task.sleep(for: .milliseconds(400 * attempt))
                }
            }
        }
        await networkRetryTask?.value
    }

    func cancelNetworkStream() async {
        networkRetryTask?.cancel()
        networkRetryTask = nil
        activeLoadGeneration &+= 1
        await stopPlayback()
        networkStatus = .idle
        showHUD(symbol: "xmark.circle", text: "Stream cancelled")
    }

    func toggleAlwaysOnTop() {
        isAlwaysOnTop.toggle()
        showHUD(symbol: isAlwaysOnTop ? "pin.fill" : "pin.slash", text: isAlwaysOnTop ? "Always on Top" : "Normal Window Level")
    }

    func toggleBorderlessWindow() {
        isBorderlessWindow.toggle()
        showHUD(symbol: isBorderlessWindow ? "rectangle.dashed" : "macwindow", text: isBorderlessWindow ? "Borderless Mode" : "Standard Chrome")
    }

    func toggleMiniPlayer() {
        if layoutMode == .miniPlayer {
            if let prev = preMiniPlayerAlwaysOnTop {
                isAlwaysOnTop = prev
                preMiniPlayerAlwaysOnTop = nil
            }
            setLayoutMode(.standard)
        } else {
            preMiniPlayerAlwaysOnTop = isAlwaysOnTop
            isAlwaysOnTop = true
            setLayoutMode(.miniPlayer)
        }
    }
}
