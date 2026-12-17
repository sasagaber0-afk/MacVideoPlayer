import AppKit
import CLibmpv
import Darwin
import Domain
import OpenGL.GL3
import OSLog
import QuartzCore

private nonisolated(unsafe) let openGLFrameworkHandle: UnsafeMutableRawPointer? = dlopen(
    "/System/Library/Frameworks/OpenGL.framework/OpenGL",
    RTLD_LAZY
)

private func mpvOpenGLGetProcAddress(_ ctx: UnsafeMutableRawPointer?, _ name: UnsafePointer<CChar>?) -> UnsafeMutableRawPointer? {
    guard let name else { return nil }
    if let bundle = CFBundleGetBundleWithIdentifier("com.apple.opengl" as CFString) {
        let symbolName = String(cString: name) as CFString
        if let sym = CFBundleGetFunctionPointerForName(bundle, symbolName) {
            return sym
        }
    }
    if let handle = openGLFrameworkHandle, let sym = dlsym(handle, name) {
        return sym
    }
    return dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
}

private func mpvRenderUpdateCallback(_ ctx: UnsafeMutableRawPointer?) {
    guard let ctx else { return }
    let layer = Unmanaged<LibmpvCAOpenGLLayer>.fromOpaque(ctx).takeUnretainedValue()
    layer.scheduleDisplay()
}

private struct WeakLayerBox: @unchecked Sendable {
    weak var layer: LibmpvCAOpenGLLayer?
}

public final class LibmpvCAOpenGLLayer: CAOpenGLLayer, @unchecked Sendable {
    private let renderLock = NSLock()
    private var renderContext: OpaquePointer?
    private var retainedCGLContext: CGLContextObj?
    private var retainedPixelFormat: CGLPixelFormatObj?
    private var pendingAttachMPV: OpaquePointer?
    private var isDetached = false
    private var displayScheduled = false
    private var lastRenderInitError: Int32 = 0
    private var renderReadyWaiters: [@Sendable (Bool) -> Void] = []
    private let glRenderCallLock = NSLock()
    private static let renderSignposter = OSSignposter(subsystem: "com.macvideoplayer.app", category: "Render")

    private let telemetryLock = NSLock()
    private var _renderedFrameCount: Int64 = 0
    private var _firstRenderedUptimeNs: UInt64?
    private var _lastRenderedUptimeNs: UInt64?
    private var _frameIntervalsMs: [Double] = []
    private var _frameIntervalWriteIndex: Int = 0
    private static let maxFrameIntervalSamples = 3600
    public nonisolated(unsafe) var onFrameRendered: (@Sendable (UInt64) -> Void)?

    public func resetMediaRenderTelemetry() {
        telemetryLock.withLock {
            _renderedFrameCount = 0
            _firstRenderedUptimeNs = nil
            _lastRenderedUptimeNs = nil
            _frameIntervalsMs.removeAll(keepingCapacity: true)
            _frameIntervalWriteIndex = 0
        }
    }

    public func currentRenderTelemetry() -> (renderedFrames: Int64, firstRenderedUptimeNs: UInt64?, p50Ms: Double, p95Ms: Double, maxMs: Double) {
        telemetryLock.withLock {
            let count = _renderedFrameCount
            let first = _firstRenderedUptimeNs
            guard !_frameIntervalsMs.isEmpty else {
                return (count, first, 0, 0, 0)
            }
            let sorted = _frameIntervalsMs.sorted()
            let p50 = sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * 0.50).rounded()))]
            let p95 = sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * 0.95).rounded()))]
            let mx = sorted.last ?? 0
            return (count, first, p50, p95, mx)
        }
    }

    public var isRenderContextReady: Bool {
        renderLock.withLock { renderContext != nil && !isDetached }
    }

    public var lastRenderContextError: Int32 {
        renderLock.withLock { lastRenderInitError }
    }

    public func waitForRenderContextReady(timeout: TimeInterval) async -> Bool {
        if isRenderContextReady { return true }
        let detached = renderLock.withLock { isDetached }
        if detached { return false }

        final class WaitState: @unchecked Sendable {
            let lock = NSLock()
            var resumed = false
            var continuation: CheckedContinuation<Bool, Never>?
        }
        let state = WaitState()

        let timeoutTask = Task { @Sendable [weak self, state] in
            try? await Task.sleep(for: .milliseconds(Int(max(10, timeout * 1000))))
            let cont: CheckedContinuation<Bool, Never>? = state.lock.withLock {
                guard !state.resumed else { return nil }
                state.resumed = true
                let c = state.continuation
                state.continuation = nil
                return c
            }
            cont?.resume(returning: self?.isRenderContextReady ?? false)
        }

        let ready = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            let resumeOnce: @Sendable (Bool) -> Void = { result in
                let target: CheckedContinuation<Bool, Never>? = state.lock.withLock {
                    guard !state.resumed else { return nil }
                    state.resumed = true
                    let c = state.continuation
                    state.continuation = nil
                    return c
                }
                target?.resume(returning: result)
            }
            var immediateResult: Bool?
            renderLock.withLock {
                if renderContext != nil && !isDetached {
                    immediateResult = true
                } else if isDetached {
                    immediateResult = false
                } else {
                    state.lock.withLock {
                        if state.resumed {
                            immediateResult = false
                        } else {
                            state.continuation = cont
                        }
                    }
                    if immediateResult == nil {
                        renderReadyWaiters.append(resumeOnce)
                    }
                }
            }
            if let immediateResult {
                let target: CheckedContinuation<Bool, Never>? = state.lock.withLock {
                    guard !state.resumed else { return nil }
                    state.resumed = true
                    state.continuation = nil
                    return cont
                }
                target?.resume(returning: immediateResult)
            }
        }
        timeoutTask.cancel()
        return ready
    }

    override init() {
        super.init()
        isAsynchronous = false
        needsDisplayOnBoundsChange = true
        contentsGravity = .resizeAspect
        backgroundColor = NSColor.black.cgColor
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func attach(mpvHandle: OpaquePointer) {
        renderLock.withLock {
            isDetached = false
            pendingAttachMPV = mpvHandle
        }
        let box = WeakLayerBox(layer: self)
        DispatchQueue.main.async {
            guard let layer = box.layer else { return }
            let detached = layer.renderLock.withLock { layer.isDetached }
            guard !detached else { return }
            layer.setNeedsDisplay()
            layer.displayIfNeeded()
        }
        scheduleDisplay()
    }

    func detach() {
        var ctxToFree: OpaquePointer?
        var cglToMakeCurrent: CGLContextObj?
        var waiters: [@Sendable (Bool) -> Void] = []
        renderLock.withLock {
            isDetached = true
            displayScheduled = false
            pendingAttachMPV = nil
            ctxToFree = renderContext
            renderContext = nil
            cglToMakeCurrent = retainedCGLContext
            waiters = renderReadyWaiters
            renderReadyWaiters.removeAll()
        }
        for waiter in waiters {
            waiter(false)
        }
        if let ctxToFree {
            mpv_render_context_set_update_callback(ctxToFree, nil, nil)
            glRenderCallLock.withLock {
                if let cglToMakeCurrent {
                    CGLLockContext(cglToMakeCurrent)
                    CGLSetCurrentContext(cglToMakeCurrent)
                }
                mpv_render_context_free(ctxToFree)
                if let cglToMakeCurrent {
                    CGLSetCurrentContext(nil)
                    CGLUnlockContext(cglToMakeCurrent)
                }
            }
        }
        renderLock.withLock {
            if let cgl = retainedCGLContext {
                CGLReleaseContext(cgl)
                retainedCGLContext = nil
            }
            if let pf = retainedPixelFormat {
                CGLReleasePixelFormat(pf)
                retainedPixelFormat = nil
            }
        }
    }

    func scheduleDisplay() {
        let shouldDispatch = renderLock.withLock { () -> Bool in
            guard !isDetached, !displayScheduled else { return false }
            displayScheduled = true
            return true
        }
        guard shouldDispatch else { return }
        let box = WeakLayerBox(layer: self)
        DispatchQueue.main.async {
            guard let layer = box.layer else { return }
            let detached = layer.renderLock.withLock { () -> Bool in
                layer.displayScheduled = false
                return layer.isDetached
            }
            guard !detached else { return }
            layer.setNeedsDisplay()
        }
    }

    public override func copyCGLPixelFormat(forDisplayMask mask: UInt32) -> CGLPixelFormatObj {
        let attrs: [CGLPixelFormatAttribute] = [
            kCGLPFAOpenGLProfile, CGLPixelFormatAttribute(kCGLOGLPVersion_3_2_Core.rawValue),
            kCGLPFAAccelerated,
            kCGLPFADoubleBuffer,
            kCGLPFASupportsAutomaticGraphicsSwitching,
            kCGLPFAColorSize, CGLPixelFormatAttribute(24),
            kCGLPFAAlphaSize, CGLPixelFormatAttribute(8),
            CGLPixelFormatAttribute(0)
        ]
        var pix: CGLPixelFormatObj?
        var num: GLint = 0
        let err = CGLChoosePixelFormat(attrs, &pix, &num)
        if err == kCGLNoError, let pix {
            return pix
        }
        return super.copyCGLPixelFormat(forDisplayMask: mask)
    }

    public override func canDraw(
        inCGLContext ctx: CGLContextObj,
        pixelFormat pf: CGLPixelFormatObj,
        forLayerTime t: CFTimeInterval,
        displayTime ts: UnsafePointer<CVTimeStamp>?
    ) -> Bool {
        renderLock.withLock {
            !isDetached && (renderContext != nil || pendingAttachMPV != nil) && bounds.width > 1 && bounds.height > 1
        }
    }

    public override func draw(
        inCGLContext ctx: CGLContextObj,
        pixelFormat pf: CGLPixelFormatObj,
        forLayerTime t: CFTimeInterval,
        displayTime ts: UnsafePointer<CVTimeStamp>?
    ) {
        CGLLockContext(ctx)
        CGLSetCurrentContext(ctx)
        defer {
            CGLSetCurrentContext(nil)
            CGLUnlockContext(ctx)
        }

        let mpvCtx = ensureRenderContext(cglContext: ctx, pixelFormat: pf)
        guard let mpvCtx else {
            glClearColor(0, 0, 0, 1)
            glClear(GLbitfield(GL_COLOR_BUFFER_BIT))
            return
        }

        var fbo: GLint = 0
        glGetIntegerv(GLenum(GL_DRAW_FRAMEBUFFER_BINDING), &fbo)
        var viewport: [GLint] = [0, 0, 0, 0]
        glGetIntegerv(GLenum(GL_VIEWPORT), &viewport)

        let fbWidth = max(1, viewport[2] > 0 ? viewport[2] : Int32(bounds.width * contentsScale))
        let fbHeight = max(1, viewport[3] > 0 ? viewport[3] : Int32(bounds.height * contentsScale))

        var openglFBO = mpv_opengl_fbo(
            fbo: fbo,
            w: fbWidth,
            h: fbHeight,
            internal_format: 0
        )
        var flipY: CInt = 1
        var blockForTargetTime: CInt = 0

        _ = mpv_render_context_update(mpvCtx)
        var renderStatus: CInt = 0
        let signpostState = Self.renderSignposter.beginInterval("GLRenderFrame")
        withUnsafeMutablePointer(to: &openglFBO) { fboPtr in
            withUnsafeMutablePointer(to: &flipY) { flipPtr in
                withUnsafeMutablePointer(to: &blockForTargetTime) { blockPtr in
                    var params = [
                        mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_FBO, data: fboPtr),
                        mpv_render_param(type: MPV_RENDER_PARAM_FLIP_Y, data: flipPtr),
                        mpv_render_param(type: MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, data: blockPtr),
                        mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)
                    ]
                    renderStatus = glRenderCallLock.withLock {
                        params.withUnsafeMutableBufferPointer { buf in
                            mpv_render_context_render(mpvCtx, buf.baseAddress)
                        }
                    }
                }
            }
        }
        mpv_render_context_report_swap(mpvCtx)
        Self.renderSignposter.endInterval("GLRenderFrame", signpostState)

        if renderStatus >= 0 {
            let nowNs = DispatchTime.now().uptimeNanoseconds
            let callback: (@Sendable (UInt64) -> Void)? = telemetryLock.withLock {
                _renderedFrameCount += 1
                if _firstRenderedUptimeNs == nil {
                    _firstRenderedUptimeNs = nowNs
                }
                if let prev = _lastRenderedUptimeNs, nowNs > prev {
                    let dtMs = Double(nowNs - prev) / 1_000_000.0
                    if _frameIntervalsMs.count < Self.maxFrameIntervalSamples {
                        _frameIntervalsMs.append(dtMs)
                    } else {
                        _frameIntervalsMs[_frameIntervalWriteIndex] = dtMs
                        _frameIntervalWriteIndex = (_frameIntervalWriteIndex + 1) % Self.maxFrameIntervalSamples
                    }
                }
                _lastRenderedUptimeNs = nowNs
                return onFrameRendered
            }
            callback?(nowNs)
        }
    }

    private func ensureRenderContext(cglContext: CGLContextObj, pixelFormat: CGLPixelFormatObj) -> OpaquePointer? {
        var existing: OpaquePointer?
        var pendingHandle: OpaquePointer?
        renderLock.withLock {
            if isDetached { return }
            existing = renderContext
            if existing == nil {
                pendingHandle = pendingAttachMPV
            }
        }
        if let existing { return existing }
        guard let mpvHandle = pendingHandle else { return nil }

        var initParams = mpv_opengl_init_params(
            get_proc_address: mpvOpenGLGetProcAddress,
            get_proc_address_ctx: nil
        )
        let apiType = strdup(MPV_RENDER_API_TYPE_OPENGL)
        defer { free(apiType) }

        var newCtx: OpaquePointer?
        let rc = withUnsafeMutablePointer(to: &initParams) { initPtr in
            var params = [
                mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: apiType),
                mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, data: initPtr),
                mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)
            ]
            return params.withUnsafeMutableBufferPointer { buf in
                mpv_render_context_create(&newCtx, mpvHandle, buf.baseAddress)
            }
        }

        guard rc >= 0, let created = newCtx else {
            renderLock.withLock {
                lastRenderInitError = rc
            }
            return nil
        }

        var shouldFreeImmediately = false
        var waiters: [@Sendable (Bool) -> Void] = []
        renderLock.withLock {
            if isDetached || renderContext != nil {
                shouldFreeImmediately = true
            } else {
                renderContext = created
                pendingAttachMPV = nil
                CGLRetainContext(cglContext)
                CGLRetainPixelFormat(pixelFormat)
                retainedCGLContext = cglContext
                retainedPixelFormat = pixelFormat
                waiters = renderReadyWaiters
                renderReadyWaiters.removeAll()
            }
        }
        for waiter in waiters {
            waiter(true)
        }

        if shouldFreeImmediately {
            mpv_render_context_free(created)
            return nil
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        mpv_render_context_set_update_callback(created, mpvRenderUpdateCallback, selfPtr)
        return created
    }

    /// Captures the exact composited OpenGL output (video + ASS/SRT/VTT/dual subtitles) using an offscreen FBO.
    public func captureRenderedPNG(to destination: URL, width: Int32 = 1280, height: Int32 = 720) throws {
        var mpvCtx: OpaquePointer?
        var cgl: CGLContextObj?
        renderLock.withLock {
            if !isDetached {
                mpvCtx = renderContext
                cgl = retainedCGLContext
            }
        }
        guard let mpvCtx, let cgl else {
            throw PlaybackError.commandFailed("OpenGL render context is not initialized yet")
        }

        let targetW = max(640, width)
        let targetH = max(360, height)
        let byteCount = Int(targetW) * Int(targetH) * 4
        var rgbaBuffer = [UInt8](repeating: 0, count: byteCount)

        try glRenderCallLock.withLock {
            CGLLockContext(cgl)
            CGLSetCurrentContext(cgl)
            defer {
                glBindFramebuffer(GLenum(GL_FRAMEBUFFER), 0)
                CGLSetCurrentContext(nil)
                CGLUnlockContext(cgl)
            }

            var prevFBO: GLint = 0
            glGetIntegerv(GLenum(GL_DRAW_FRAMEBUFFER_BINDING), &prevFBO)

            var fbo: GLuint = 0
            var tex: GLuint = 0
            glGenFramebuffers(1, &fbo)
            glGenTextures(1, &tex)
            defer {
                glBindFramebuffer(GLenum(GL_FRAMEBUFFER), GLuint(max(0, prevFBO)))
                glDeleteFramebuffers(1, &fbo)
                glDeleteTextures(1, &tex)
            }

            glBindTexture(GLenum(GL_TEXTURE_2D), tex)
            glTexImage2D(GLenum(GL_TEXTURE_2D), 0, GL_RGBA8, targetW, targetH, 0, GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), nil)
            glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MIN_FILTER), GL_LINEAR)
            glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MAG_FILTER), GL_LINEAR)

            glBindFramebuffer(GLenum(GL_FRAMEBUFFER), fbo)
            glFramebufferTexture2D(GLenum(GL_FRAMEBUFFER), GLenum(GL_COLOR_ATTACHMENT0), GLenum(GL_TEXTURE_2D), tex, 0)
            glBindTexture(GLenum(GL_TEXTURE_2D), 0)

            let status = glCheckFramebufferStatus(GLenum(GL_FRAMEBUFFER))
            guard status == GLenum(GL_FRAMEBUFFER_COMPLETE) else {
                throw PlaybackError.commandFailed("Offscreen GL FBO incomplete: \(status)")
            }

            glViewport(0, 0, targetW, targetH)
            glClearColor(0, 0, 0, 1)
            glClear(GLbitfield(GL_COLOR_BUFFER_BIT))

            var openglFBO = mpv_opengl_fbo(
                fbo: GLint(fbo),
                w: targetW,
                h: targetH,
                internal_format: GLint(GL_RGBA8)
            )
            // glReadPixels returns row 0 at bottom-left whereas CGImage expects row 0 at top-left,
            // so pass flipY=0 for FBO capture (opposite of CAOpenGLLayer's flipY=1 presentation).
            var flipY: CInt = 0

            _ = mpv_render_context_update(mpvCtx)
            let renderRC = withUnsafeMutablePointer(to: &openglFBO) { fboPtr in
                withUnsafeMutablePointer(to: &flipY) { flipPtr in
                    var params = [
                        mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_FBO, data: fboPtr),
                        mpv_render_param(type: MPV_RENDER_PARAM_FLIP_Y, data: flipPtr),
                        mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)
                    ]
                    return params.withUnsafeMutableBufferPointer { buf in
                        mpv_render_context_render(mpvCtx, buf.baseAddress)
                    }
                }
            }
            guard renderRC >= 0 else {
                throw PlaybackError.commandFailed("mpv_render_context_render failed: \(renderRC)")
            }

            glBindFramebuffer(GLenum(GL_FRAMEBUFFER), fbo)
            glReadBuffer(GLenum(GL_COLOR_ATTACHMENT0))
            glFinish()
            rgbaBuffer.withUnsafeMutableBytes { ptr in
                glReadPixels(0, 0, targetW, targetH, GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), ptr.baseAddress)
            }
        }

        let rawData = Data(rgbaBuffer)
        guard let provider = CGDataProvider(data: rawData as CFData) else {
            throw PlaybackError.commandFailed("Failed creating CGDataProvider")
        }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        guard let cgImage = CGImage(
            width: Int(targetW),
            height: Int(targetH),
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: Int(targetW) * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ) else {
            throw PlaybackError.commandFailed("Failed creating CGImage from GL framebuffer")
        }

        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw PlaybackError.commandFailed("Failed encoding PNG")
        }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try pngData.write(to: destination)
    }
}

@MainActor
public final class LibmpvOpenGLLayerView: NSView, VideoRenderHost {
    public var hostView: NSView { self }
    public nonisolated let glLayer = LibmpvCAOpenGLLayer()
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // Layer-hosting NSView: assign custom layer before enabling wantsLayer.
        layer = glLayer
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        glLayer.frame = bounds
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer = screenObserver {
            NotificationCenter.default.removeObserver(observer)
            screenObserver = nil
        }
        updateBackingScale()
        if let window {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeScreenNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.updateBackingScale()
                }
            }
            if !glLayer.isRenderContextReady && bounds.width > 1 && bounds.height > 1 {
                nudgeRenderDisplay()
            }
        }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBackingScale()
    }

    public override func layout() {
        super.layout()
        let frameChanged = glLayer.frame != bounds
        if frameChanged {
            glLayer.frame = bounds
        }
        if window != nil && bounds.width > 1 && bounds.height > 1 && !glLayer.isRenderContextReady {
            nudgeRenderDisplay()
        } else if frameChanged {
            glLayer.scheduleDisplay()
        }
    }

    public func attach(mpvHandle: OpaquePointer) {
        glLayer.frame = bounds
        glLayer.attach(mpvHandle: mpvHandle)
        if window != nil && bounds.width > 1 && bounds.height > 1 {
            glLayer.setNeedsDisplay()
            glLayer.displayIfNeeded()
            CATransaction.flush()
        }
    }

    public func nudgeRenderDisplay() {
        glLayer.frame = bounds
        glLayer.setNeedsDisplay()
        glLayer.displayIfNeeded()
        CATransaction.flush()
    }

    public func detach() {
        glLayer.detach()
    }

    private func updateBackingScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        if glLayer.contentsScale != scale {
            glLayer.contentsScale = scale
        }
        glLayer.scheduleDisplay()
    }

    deinit {
        if let observer = screenObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
