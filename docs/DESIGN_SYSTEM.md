# MacVideoPlayer — Design System & Liquid Glass Guidelines

**Visual Direction:** Premium native Apple Liquid Glass over a calm, cinema-focused media canvas  
**SDK Verification (Phase 0):** `SwiftUICore.GlassEffectContainer`, `.glassEffect(_:in:)`, `.glassEffectTransition(_:)`, `.glassEffectUnion(id:namespace:)`, and `.glassEffectID(_:in:)` verified present in `MacOSX27.2.sdk` gated at `@available(macOS 26.0, *)`.  
**Skill Binding:** All UI work must follow `.agents/skills/macos-liquid-glass-design/SKILL.md`.

---

## 1. Liquid Glass Hierarchy Law

> **Liquid Glass belongs strictly to the functional layer — never to the content layer.**

| Layer | Examples | Material Treatment |
|---|---|---|
| **Media Canvas** | Active video frame (`NSView` / Metal / OpenGL layer) | Zero overlay blur or tint; pure video pixels (`#000000` letterbox/cinema backing) |
| **Functional / Transient Layer** | Floating playback transport bar, volume/speed pill, seek HUD badge, PiP / mini-HUD controls | Native `@available(macOS 26.0, *)` `.glassEffect(.regular, in: ...)` (or `.clear` only over full-bleed rich video where contrast passes) inside `GlassEffectContainer` |
| **Window Chrome & Navigation** | Main toolbar, `NavigationSplitView` sidebar, `.inspector` column | Standard Apple macOS window toolbar & sidebar materials (auto-adopted on macOS 26+) |
| **Dense Reading & Study Content** | Transcript reader, Notes editor, Bookmarks list, Flashcard Blind Review pane, Studio inspectors, Library Grid/List | Standard adaptive system surfaces (`Color(nsColor: .windowBackgroundColor)`, `.controlBackgroundColor`, `.textBackgroundColor`) — **no stacked glass cards** |

### OS Fallback & Accessibility Override Rules

- **Reduce Transparency (`accessibilityReduceTransparency`):** Automatically swap floating `.glassEffect` capsules to a high-legibility opaque adaptive surface (`Material` disabled, solid semantic surface + crisp 1pt hairline border).
- **Increase Contrast (`colorSchemeContrast == .increased`):** Apply explicit 1pt border (`primary.opacity(0.32)`), remove low-contrast secondary text dimming, and reinforce scrubber track contrast.
- **Reduce Motion (`accessibilityReduceMotion`):** Disable spring morphs and glass container transitions; use instant state switches or brief linear opacity fades (`<= 0.12s`).
- **Pre-macOS 26 Fallback Policy:** Baseline target is **macOS 26+**. If older macOS support is explicitly requested later, fallback uses AppKit `NSVisualEffectView` (`.hudWindow` / `.sidebar`) without falsely claiming native Liquid Glass parity.

---

## 2. Design Tokens

### 2.1 Color & Semantic Tokens

Never hardcode arbitrary neon/SaaS gradients. Use system-adaptive semantic tokens plus user-selectable accent override (Phase 11):

| Token | Light Mode Role | Dark / Theater Role | OLED Pure-Black Option |
|---|---|---|---|
| `mvp.surface.canvas` | `#000000` (when playing) / `.windowBackgroundColor` (empty) | `#000000` | `#000000` |
| `mvp.surface.panel` | `NSColor.windowBackgroundColor` | `NSColor.windowBackgroundColor` | `#08080A` |
| `mvp.surface.elevated` | `NSColor.controlBackgroundColor` | `NSColor.controlBackgroundColor` | `#121216` |
| `mvp.text.primary` | `Color.primary` | `Color.primary` | `#FFFFFF` |
| `mvp.text.secondary` | `Color.secondary` | `Color.secondary` | `#A6A6B0` |
| `mvp.accent.primary` | `Color.accentColor` (system or custom) | `Color.accentColor` | `Color.accentColor` |
| `mvp.marker.chapter` | System Indigo (`#5E5CE6`) + chapter flag icon | System Indigo | System Indigo |
| `mvp.marker.bookmark` | System Amber/Orange (`#FF9F0A`) + bookmark icon | System Amber | System Amber |
| `mvp.marker.note` | System Teal (`#30B0C7`) + note icon | System Teal | System Teal |
| `mvp.marker.question` | System Purple (`#BF5AF2`) + questionmark icon | System Purple | System Purple |
| `mvp.marker.review` | System Red/Pink (`#FF375F`) + exclamation icon | System Red/Pink | System Red/Pink |
| `mvp.status.available` | System Green (`#34C759`) + checkmark badge | System Green | System Green |
| `mvp.status.offline` | System Orange (`#FF9F0A`) + external drive badge | System Orange | System Orange |
| `mvp.status.error` | System Red (`#FF3B30`) + triangle badge | System Red | System Red |

*Note:* Every status and marker token pairs color with a distinct SF Symbol (`color` alone is never used to convey meaning).

### 2.2 Typography Scale (Native San Francisco)

Use native system typography (`Font.system(...)`). Custom fonts are strictly scoped to Subtitle rendering and never bundled without shaping/license audit.

| Token | Style | Usage |
|---|---|---|
| `mvp.type.title` | `.title2.weight(.semibold)` | Empty-state headings, Library collection headers |
| `mvp.type.section` | `.headline` | Studio groups, Study workspace headers |
| `mvp.type.body` | `.body` | Notes, Transcript segments (respects dynamic sizing) |
| `mvp.type.control` | `.callout.weight(.medium)` | Transport labels, popover items |
| `mvp.type.caption` | `.caption` | Track metadata, codec badges |
| `mvp.type.timecode` | `.caption.monospacedDigit()` / `.callout.monospacedDigit()` | Elapsed/remaining timecodes, seek HUD, bookmark timestamps |

### 2.3 Spacing & Corner-Radius Scale

- **Spacing (`4pt` grid):** `xs = 4`, `sm = 8`, `md = 12`, `lg = 16`, `xl = 24`, `xxl = 32`.
- **Corner Radii:**
  - `radius.xs = 4pt` (timeline ticks, miniature tags)
  - `radius.sm = 8pt` (inspector inner inputs, thumbnails)
  - `radius.md = 12pt` (popover panels, studio cards, list selections)
  - `radius.lg = 16pt` (floating timeline/HUD containers)
  - `radius.pill = 999pt` / `Capsule()` (floating Liquid Glass transport cluster & HUD chips)

### 2.4 Elevation & Motion Rules

- **Elevation:** Depth comes from native window layering and restrained Liquid Glass translucency — avoid stacking drop shadows or glowing borders.
- **Motion:**
  - Control auto-hide fade: `easeInOut(duration: 0.20)` on pointer exit/idle (disabled or shortened under `accessibilityReduceMotion`).
  - Glass morph transitions (`glassEffectTransition`): smooth `.spring(response: 0.28, dampingFraction: 0.86)` only for functional control expansion (e.g., revealing speed/volume slider).
  - Zero continuous ambient animations, pulsing badges, or bouncy transitions over playing video.

### 2.5 Icons & Control Sizing (SF Symbols)

- **Icons:** 100% SF Symbols (`play.fill`, `pause.fill`, `gobackward.10`, `goforward.10`, `speaker.wave.2.fill`, `captions.bubble`, `bookmark.fill`, `note.text`, `questionmark.circle`, `rectangle.on.rectangle`, `pip.enter`, `arrow.up.left.and.arrow.down.right`).
- **Hit Areas:**
  - Primary Play/Pause button: minimum `36×36 pt` hit target.
  - Secondary transport / studio buttons: minimum `28×28 pt` hit target.
  - Timeline scrubber track height: `6 pt` visual track (`8 pt` active hover) inside a `24 pt` vertical hit target for effortless pointer grabbing.

---

## 3. Window Composition Blueprint

### 3.1 Watch Mode (Default)

- Native macOS titlebar/toolbar (auto-hides smoothly in Fullscreen & Theater modes).
- Full-bleed video canvas.
- Centered lower floating `GlassEffectContainer` capsule (`maxWidth: 680 pt` or adaptive to narrow windows) housing: Play/Pause, `-5s` / `+5s` (configurable), Timeline scrubber + monospaced elapsed/remaining time, Audio & Subtitle track menus, **anchored Sync Delay popover** (`SyncDelayPopoverView`), Volume, Speed chip, Subtitle Studio toggle (`⌥⌘S`), Fullscreen toggle.
- Auto-hides cleanly after user-configured idle timeout when playing; stays visible when hovered, paused, keyboard-focused, or while `isDelayPopoverPresented` is active.
- **Subtitle Studio Inspector (`SubtitleStudioView`, 340 pt trailing panel):** Uses native `.regularMaterial` inspector chrome (never stacked floating glass over dense controls) with segmented tabs (`Presets`, `Text`, `Outline & Bg`, `Layout & Dual`) keeping the video canvas live on the left in both Light and Dark appearances.
- **Video Studio & Audio Studio Inspectors (`VideoStudioView`, `AudioStudioView`, 340 pt trailing panels):** Match the exact `.regularMaterial` inspector width and segmented tab hierarchy (`Zoom & Pan`, `Transform`, `Image`, `Presets` for Video Studio; `Equalizer`, `DSP & Channels`, `Presets`, `Output` for Audio Studio) with live canvas preview and a top-trailing floating `.mvpGlassSurface` Zoom Badge (`canvas.zoomBadge`) when zoomed or panned.

### 3.2 Study Workspace Mode (Phase 6 Implemented)

- Video canvas remains anchored at primary visual scale with Watch Mode cleanly untouched when toggled off.
- Resizable trailing `StudyWorkspaceView` inspector (`320–560 pt` via interactive divider) using clean `.regularMaterial` background (never stacked floating glass over dense notes/lists) with segmented tabs: `Notes` | `Bookmarks` | `Chapters` | `Q & Cards` | `Review`.
- Distinct, non-conflated progress strip displays **Unique Watched %** (`WatchedSegmentTracker`) alongside **Study Session Time** (`StudySessionTimer`) and Start/Pause/End controls.
- `BlindReviewSheetView` keeps concealed answers completely absent from both the rendered view tree and VoiceOver accessibility tree until the user explicitly triggers Reveal (`Return`).
- Text editors/fields in `StudyWorkspaceView` track focus via `PlayerViewModel.isTextEditingFocused` so plain-key playback shortcuts (`Space`, arrows, `L`, `M`, `S`, `H`, `F`) are automatically disabled while typing study notes.

---

## 4. Standard Component States

Every primary screen and inspector must explicitly implement:

1. **Empty State:** Honest icon + clear statement + primary action (e.g., *"Open Video (⌘O) or Drop Media Here"*, *"No Transcript Imported — Import SRT/VTT/TXT or Add Segment"*).
2. **Loading / Buffering State:** Subtle native `ProgressView` spinner without freezing window chrome; cancellable for network streams and folder scans.
3. **Disabled / Unsupported Capability State:** Control clearly disabled with `.help(...)` tooltip explaining the actual engine/hardware constraint (e.g., *"Dual subtitles require an engine track capable of secondary rendering"* or *"Hardware VideoToolbox unavailable for AV1 on Apple M1; decoding in software"*).
4. **Warning / Offline State:** Non-blocking banner for moved/offline external drives with direct `Locate File…` / `Relink` action.
5. **Error State:** Actionable recovery view (`Open Another File`, `Retry`, `View Playback Diagnostics`) displaying real domain error details.

---

## 5. Preview & Verification Rule

Before any Phase 2+ feature is marked complete, produce SwiftUI `#Preview` blocks for Light and Dark appearances across compact (`800×520`), standard (`1280×800`), and wide (`1600×960`) sizes, **plus** run the live macOS app against real bright and dark video frames and inspect screenshots directly.

---

## Phase 7 Transcript Workspace Tokens & Layout

- `StudyWorkspaceView` uses a scrollable 6-tab bar (`Notes`, `Script`, `Marks`, `Chaps`, `Cards`, `Queue`) with compact titles below `430 pt` so `800×520` windows with `320 pt` panels never clip controls.
- `TranscriptWorkspaceView` uses `LazyVStack` + `ScrollViewReader`, distinct active-segment accent border vs search-match highlight, explicit `"Untimed"` badges for plain-text imports, and native confirmation sheets before replacing transcripts or importing with parser warnings.
