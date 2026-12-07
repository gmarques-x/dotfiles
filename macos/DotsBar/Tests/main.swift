import Foundation

var failures = 0

func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    if actual != expected {
        failures += 1
        fputs("FAIL: \(label) (got \(actual), want \(expected))\n", stderr)
    }
}

func expectTrue(_ condition: Bool, _ label: String) {
    if !condition {
        failures += 1
        fputs("FAIL: \(label)\n", stderr)
    }
}

// 1. Chevron mapping: `<` when closed, `>` when open
expect(BarState.collapsed.chevronSymbolName, "chevron.left", "closed uses chevron.left (<)")
expect(BarState.collapsed.chevronFallbackTitle, "<", "closed fallback title is <")
expect(BarState.expanded.chevronSymbolName, "chevron.right", "open uses chevron.right (>)")
expect(BarState.expanded.chevronFallbackTitle, ">", "open fallback title is >")

// 2. Toggle transitions
expect(BarState.collapsed.toggled, .expanded, "collapsed toggles to expanded")
expect(BarState.expanded.toggled, .collapsed, "expanded toggles to collapsed")

// 3. Adaptive collapsed spacer width (fits within macOS 26/27 menu bar tray without eviction)
let notchedNormal = BarLayout.collapsedSpacerLength(
    toggleMinX: 1237,
    screenMinX: 0,
    screenWidth: 1920,
    auxiliaryTopRightMinX: 1064,
    auxiliaryTopRightWidth: 856
)
expect(notchedNormal, 209.0, "notched normal toggle: gap (173) + 36 = 209")

let notchedFarRight = BarLayout.collapsedSpacerLength(
    toggleMinX: 1880,
    screenMinX: 0,
    screenWidth: 1920,
    auxiliaryTopRightMinX: 1064,
    auxiliaryTopRightWidth: 856
)
expect(notchedFarRight, 808.0, "notched far-right toggle caps safely below auxWidth")
expectTrue(notchedFarRight < 856.0, "notched collapsed length never exceeds auxRight width")

let notchedNearNotch = BarLayout.collapsedSpacerLength(
    toggleMinX: 1090,
    screenMinX: 0,
    screenWidth: 1920,
    auxiliaryTopRightMinX: 1064,
    auxiliaryTopRightWidth: 856
)
expect(notchedNearNotch, BarLayout.minCollapsedSpacerLength, "notched near-notch enforces minimum curtain")

let nonNotched = BarLayout.collapsedSpacerLength(
    toggleMinX: 2100,
    screenMinX: 0,
    screenWidth: 2560,
    auxiliaryTopRightMinX: nil,
    auxiliaryTopRightWidth: nil
)
expect(nonNotched, BarLayout.nonNotchedMaxSpacerLength, "non-notched external display caps at 840pt")

let fallback = BarLayout.collapsedSpacerLength(
    toggleMinX: nil,
    screenMinX: nil,
    screenWidth: nil,
    auxiliaryTopRightMinX: nil,
    auxiliaryTopRightWidth: nil
)
expect(fallback, BarLayout.fallbackCollapsedSpacerLength, "missing geometry uses safe fallback")

// 4. Self-hide safety guard
expect(BarLayout.canCollapse(spacerMinX: 800, toggleMinX: 820), true, "spacer left of toggle -> can collapse")
expect(BarLayout.canCollapse(spacerMinX: 840, toggleMinX: 820), false, "spacer right of toggle -> refuse collapse")
expect(BarLayout.canCollapse(spacerMinX: 820, toggleMinX: 820), false, "spacer equal to toggle -> refuse collapse")
expect(BarLayout.canCollapse(spacerMinX: nil, toggleMinX: 820), false, "missing spacer frame -> refuse collapse")

// 5. Click routing
expect(BarClickRouter.action(isRightClick: false, isControlPressed: false), .toggle, "left click -> toggle")
expect(BarClickRouter.action(isRightClick: true, isControlPressed: false), .showSettingsMenu, "right click -> settings menu")
expect(BarClickRouter.action(isRightClick: false, isControlPressed: true), .showSettingsMenu, "ctrl+left click -> settings menu")

if failures == 0 {
    print("all DotsBar Swift tests passed")
    exit(0)
} else {
    fputs("\(failures) DotsBar Swift test(s) failed\n", stderr)
    exit(1)
}
