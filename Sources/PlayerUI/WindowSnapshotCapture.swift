import AppKit
import CoreGraphics
import Domain
import Foundation

@MainActor
public enum WindowSnapshotCapture {
    public static func capture(window: NSWindow, to destination: URL) throws {
        let targetWindow = window.attachedSheet ?? window
        targetWindow.displayIfNeeded()
        CATransaction.flush()

        let windowID = CGWindowID(targetWindow.windowNumber)
        guard windowID != 0 else {
            throw PlaybackError.commandFailed("Invalid window number for snapshot capture")
        }

        guard let cgHandle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let sym = dlsym(cgHandle, "CGWindowListCreateImage") else {
            throw PlaybackError.commandFailed("CGWindowListCreateImage symbol unavailable")
        }

        typealias WindowImageFn = @convention(c) (CGRect, UInt32, CGWindowID, UInt32) -> CGImage?
        let createImage = unsafeBitCast(sym, to: WindowImageFn.self)

        // kCGWindowListOptionIncludingWindow = 1 << 3, kCGWindowImageBoundsIgnoreFraming = 1 << 0
        guard let image = createImage(.null, 1 << 3, windowID, 1) else {
            throw PlaybackError.commandFailed("WindowServer snapshot unavailable for window \(windowID)")
        }

        let rep = NSBitmapImageRep(cgImage: image)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw PlaybackError.commandFailed("Failed encoding window PNG snapshot")
        }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try pngData.write(to: destination)
    }
}
