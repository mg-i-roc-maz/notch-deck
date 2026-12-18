# The new MacBook Pro camera cutout (Dynamic Island) and notch-deck

Researched 2026-12-18. Primary sources only (apple.com newsroom and product pages, support.apple.com tech specs, developer.apple.com, local macOS SDK headers, this Mac). Anything not confirmed by a source is marked **unverified**.

Code under review: `Sources/PanelController.swift`, `hotZone(_:)` and `panelTop(_:)` (lines 83-101).

## 1. Which MacBook Pro changed the cutout, and how

| Model | Announced / available | Cutout | Source |
|---|---|---|---|
| 14" and 16" MacBook Pro with **PROLED XDR Display** (M5 Pro / M5 Max) | Announced and pre-order 28 Oct 2026, available 6 Nov 2026 | **Dynamic Island** ("The Dynamic Island comes to the Mac, serving as the new home for Spotlight, Live Activities, and Siri AI"). Tandem OLED, Touch built into the panel, slimmer borders (4.6 mm). | [Newsroom, Oct 2026](https://www.apple.com/newsroom/2026/10/apple-unveils-groundbreaking-macbook-pro-with-proled-xdr-display/); [product page](https://www.apple.com/macbook-pro/proled-xdr-display/); [tech specs 14"](https://support.apple.com/en-us/148301) and [16"](https://support.apple.com/en-us/148302) both list "Dynamic Island"; [Technology Overview PDF](https://www.apple.com/macbook-pro/proled-xdr-display/pdf/PROLED_XDR_Display_Technical_Paper.pdf) |
| 14" MacBook Pro (M6), Liquid Retina XDR (LCD) | Pre-order 28 Oct 2026, available 6 Nov 2026 | No Dynamic Island listed; 3024 x 1964 (same as earlier 14"); Touch "not applicable". Neither page uses the word notch, so the cutout is presumably the existing one (**unverified**). | [tech specs](https://support.apple.com/en-us/148300); [Newsroom](https://www.apple.com/newsroom/2026/10/apple-introduces-the-new-14-inch-macbook-pro-with-m6/); [product page](https://www.apple.com/macbook-pro/proled-xdr-display/) |
| 14"/16" MacBook Pro M5 Pro/Max (Mar 2026), M5 (2025) and earlier | — | No Dynamic Island listed; specs say "rounded corners at the top" (Apple's spec pages do not use the word notch). | [14" M5](https://support.apple.com/en-us/125405); [16" M5 Pro/Max](https://support.apple.com/en-us/126319) (3456 x 2234, Liquid Retina XDR) |

Display resolution (Technology Overview PDF and tech specs):

- 14" PROLED: 3024 x 1986 px at 254 ppi (previous 14" M5 LCD: 3024 x 1964, [125405](https://support.apple.com/en-us/125405)). So the new panel is 22 px (11 pt at 2x) taller at the same width.
- 16" PROLED: 3472 x 2266 px at 254 ppi, 16.3" diagonal (was 16.2").

What Apple does **not** publish (all **unverified**):

- The size of the Dynamic Island in pixels or points.
- Whether it floats below the top edge (iPhone style pill) or touches it.
- Whether it is exactly centred. Apple's pages show no dimensions; the PDF only talks about the panel.
- How tall the menu bar / safe area is on the new panel.

The only geometry statement is the standard footnote: "Measured diagonally as a standard rectangular shape. Actual viewable area is less due to rounded corners" ([148301](https://support.apple.com/en-us/148301)). The words "notch" and "camera housing" do not appear on any of the new pages.

## 2. macOS APIs that report it

### Local SDK headers

No Xcode is installed; SDKs come from Command Line Tools: `MacOSX26.5.sdk`, `MacOSX27.3.sdk` (plus symlinks `MacOSX.sdk`, `MacOSX26.sdk`, `MacOSX27.sdk`). `grep -niE 'notch|camera|auxiliary|safeArea|housing'` on `AppKit.framework/Headers/NSScreen.h`:

Both SDKs (unchanged since macOS 12):

```objc
/* Indicates the obscured distance from each edge of the screen */
@property (readonly) NSEdgeInsets safeAreaInsets API_AVAILABLE(macos(12.0));

/* The following two rects are at the top of the screen, outside the rectangle defined by safeAreaInsets, but also unobscured.  These rects are empty if there are no additional unobscured areas */
@property (readonly) NSRect auxiliaryTopLeftArea API_AVAILABLE(macos(12.0));
@property (readonly) NSRect auxiliaryTopRightArea API_AVAILABLE(macos(12.0));
```

The only NSScreen addition in the 27.3 SDK (`diff` against 26.5):

```objc
typedef NS_OPTIONS(NSUInteger, NSScreenTouchCapabilities) {
    NSScreenTouchCapabilitiesNone = 0,
    NSScreenTouchCapabilitiesMultiTouch = 0x1 << 0,
} NS_SWIFT_NAME(NSScreen.TouchCapabilities) API_AVAILABLE(macos(27.0));

@property (readonly) NSScreenTouchCapabilities touchCapabilities API_AVAILABLE(macos(27.0));
```

(26.0 had already added `CGDirectDisplayID` on NSScreen, unrelated.) A grep of AppKit and CoreGraphics headers in 27.3 for `notch|camerahousing|sensorhousing` finds nothing. **There is no new public API for the camera housing or the Dynamic Island frame in macOS 26 or 27 SDKs.**

### developer.apple.com

- [`safeAreaInsets`](https://developer.apple.com/documentation/appkit/nsscreen/safeareainsets): "On some Macs, the insets reflect the portion of the screen covered by the camera housing."
- [`auxiliaryTopRightArea`](https://developer.apple.com/documentation/appkit/nsscreen/auxiliarytoprightarea-gr2n): visible top-right part when the top inset is non-zero; `nil` in Swift if the top is not obscured.
- The [NSScreen](https://developer.apple.com/documentation/appkit/nsscreen) topic list adds only `TouchCapabilities` / `touchCapabilities`; no island/housing symbol.
- [HIG Layout](https://developer.apple.com/design/human-interface-guidelines/layout): "Avoid displaying content behind the camera housing at the top edge of the window."
- Tech talks for the new hardware: [Bring Live Activities to Mac](https://developer.apple.com/videos/play/tech-talks/111467/) (Live Activities show in the menu bar and the Dynamic Island via `ActivityConfiguration { } dynamicIsland: { }`), [Bring Touch to your Mac app](https://developer.apple.com/videos/play/tech-talks/111468/) (`NSWindow.disablesDirectTouchSystemGestures`, `allowedTouchTypes = .direct`, `NSIsTouchNative` Info.plist key), [Design for touch on Mac](https://developer.apple.com/videos/play/tech-talks/111456/). The pages read give no island geometry and no screen API; transcripts were not available to the fetch, so **unverified** whether the videos mention one.

## 3. Is the current computation still right?

Current code:

```swift
width = screen.frame.width - left.width - right.width
height = screen.safeAreaInsets.top
x = screen.frame.midX - width / 2
```

It relies on three assumptions:

1. The two auxiliary rects start at the screen's left and right edges. Holds on every notch Mac so far.
2. The cutout is centred on `frame.midX`. Holds so far; not published for the island (**unverified**).
3. The cutout reaches the top edge, so `safeAreaInsets.top` is its height. For a floating pill the safe-area top would still cover the whole band down to the pill's bottom (that is what "obscured distance from each edge" means), so the zone would still be correct, just a bit taller than the pill.

If Apple keeps reporting the island through `safeAreaInsets` + auxiliary areas (the only API that exists; whether the island is reported this way is **unverified**), the code keeps working as long as 1 and 2 hold. If the island were off-centre, or the auxiliary rects were inset from the edges, `frame.width - left.width - right.width` would give the right width but the wrong `x`, or a wrong width.

No source says the island is off-centre or that the auxiliary rects stop short of the edges, so **on all published facts the current code still works**. The change below is optional hardening, not a fix.

The hardened form takes the width from the gap between the two rects and needs no centring assumption. It stays safe whether the auxiliary rects are in global or screen-local coordinates (unknown, see caveat), because it uses only a difference of the two rects plus `screen.frame.minX`, which is global:

```swift
if screen.safeAreaInsets.top > 0,
   let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
    width = right.minX - left.maxX
    height = screen.safeAreaInsets.top
    x = screen.frame.minX + left.width   // replaces frame.midX - width / 2
}
```

It still assumes the left rect starts at the screen's left edge (weaker than today's two assumptions). On this Mac it gives the same zone as today: 645.5...824.5, width 179, centre 735.

Caveat (**unverified**): on this Mac the built-in screen's frame starts at (0, 0), so this test cannot tell whether the auxiliary rects are in global or screen-local coordinates. Do not use `left.maxX` as an absolute x until that is checked with an external display set as main.

Other effects of the new model worth knowing (**unverified**, not a geometry bug):

- The Dynamic Island is now a system UI living in the same spot as the hot zone. Its own hover/click behaviour may compete with notch-deck's panel; needs a test on the device.
- The hot zone works by polling `NSEvent.mouseLocation`. A finger on the Touch display has no hover, so a touch user cannot "hover the notch". `NSScreen.touchCapabilities` (macOS 27) can tell when this matters.

`panelTop(_:)` uses `safeAreaInsets.top` only, so it stays right as long as the inset is reported.

## 4. This Mac

- `sysctl hw.model`: `Mac14,2` — MacBook Air 13" M2 (2022), notch model (Apple's [Identify your MacBook Air](https://support.apple.com/en-us/102869): "MacBook Air (M2, 2022)").
- `system_profiler SPDisplaysDataType`: Apple M2, built-in Liquid Retina, 2560 x 1664 Retina.
- macOS 27.3 (26C62).
- Measured with a small Swift script: frame 1470 x 956 pt, scale 2, `safeAreaInsets.top` 32, left aux rect (0, 924, 645.5, 32), right aux rect (824.5, 924, 645.5, 32), `touchCapabilities` = 0. Notch = 179 x 32 pt, centred at 735.

So the user's own Mac is not the new MacBook Pro: the Dynamic Island behaviour can only be tested on a PROLED MacBook Pro.
