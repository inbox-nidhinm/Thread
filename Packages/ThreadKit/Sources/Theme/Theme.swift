import SwiftUI
import AppKit

/// Every colour, size, radius and type style in Thread, in one place:
/// Thread DS (the "Thread DS - WIP" Figma file, `yxLuTrGTRc9qemFLeZ7brL`,
/// where it names a token; the Thread-DS folder's app tokens elsewhere).
///
/// Colours are the "Twine Colours" collection on the re-DS page of the Twine
/// Figma file (RRnath7INm7WH7CGLOfLdH, node 516:1283; 11 December 2026),
/// which has a Light and a Dark mode. Each token here is that collection's
/// variable of the same name (`surface/ground` is `surfaceGround`) and
/// carries both values: it resolves to one or the other by the appearance
/// of whatever draws it, so a view, a layer or a `draw(_:)` never chooses.
/// Sizes began as Flip's (Figma file 2XErpBfGuIGNU0DkL58Ute, node 171:2055)
/// and follow the re-DS page's rules where it sets them.
///
/// Views read these and never write a literal. If a view needs a value that is
/// not here, it belongs here first.
public enum Theme {

    /// A colour with a value for each appearance, as `#RRGGBB` or
    /// `#RRGGBBAA`. AppKit asks for it again whenever the appearance
    /// changes, so a SwiftUI view follows at once; a Core Animation layer
    /// holds the value it was given and must be given it again
    /// (`viewDidChangeEffectiveAppearance`).
    static func pair(_ light: String, _ dark: String) -> Color {
        let l = rgba(light), d = rgba(dark)
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l
        })
    }

    private static func rgba(_ hex: String) -> NSColor {
        let digits = hex.dropFirst()
        let value = UInt64(digits, radix: 16) ?? 0
        let hasAlpha = digits.count == 8
        let rgb = hasAlpha ? value >> 8 : value
        let alpha = hasAlpha ? CGFloat(value & 0xFF) / 255 : 1
        return NSColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                       blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }

    // MARK: Surfaces (surface/*)

    /// The window and the page: Home's body, the canvas's surround, the tab
    /// that is showing.
    public static let surfaceGround = pair("#f7f7f2", "#292929")
    /// Panels, the tab bar, the timeline, the tracks of switches.
    public static let surfaceSunken = pair("#f2f2ec", "#212121")
    /// Cards raised on the ground.
    public static let surfaceRaised = pair("#ffffff", "#313130")
    /// Menus, pop-ups, dialogs, fields and project cards.
    public static let surfaceElevated = pair("#ffffff", "#363635")
    /// Tooltips, dark in both appearances.
    public static let surfaceTooltip = pair("#363635", "#363635")

    // MARK: Ink (ink/*)

    /// Titles, names and values.
    public static let inkPrimary = pair("#292929", "#fcfcf8")
    /// Sidebar rows, the chosen tab's label.
    public static let inkSecondaryStrong = pair("#4e4d4b", "#acada8")
    /// Labels, metadata, icons at rest.
    public static let inkSecondary = pair("#72726e", "#9e9e99")
    /// Placeholders, units, faint labels, what cannot be used.
    public static let inkTertiary = pair("#acada8", "#818179")
    /// Words on the primary button.
    public static let inkPrimaryInverse = pair("#fcfcf8", "#292929")
    /// The accent as a line or a word: the playhead's line, a focused
    /// field, a marquee. Thread's accent is purple where Twine's is olive
    /// (the user, 23 December 2026): each token named for the accent has
    /// its `purple/...` variable on the Colours page of the Figma file
    /// `52APW41jucO8Thka27x6E8`. Every other colour is Twine's.
    public static let inkAccent = pair("#8d53d3", "#cbabfe")
    /// Words on the accent and on tooltips.
    public static let inkOnAccent = pair("#fcfcf8", "#fcfcf8")
    /// Destructive items and errors.
    public static let inkDanger = pair("#bd4a30", "#ec7558")

    // MARK: Fills (fill/*)

    /// Hover and selection: a row, a menu item, a sidebar row.
    public static let fillHighlight = pair("#625a220f", "#ffffff0f")
    /// Chips, the current page's button, timeline bars, hover over
    /// something already highlighted.
    public static let fillHighlightStrong = pair("#56512e1f", "#ffffff26")
    /// The primary button: near-black, light in dark.
    public static let fillPrimary = pair("#292929", "#eaebe5")
    /// The divider inside the primary button.
    public static let fillHighlightStrongInverse = pair("#ffffff26", "#56512e1f")
    /// Purple: a switch that is on, the playhead, a checkbox, the accent
    /// button.
    public static let fillAccent = pair("#a770f0", "#a770f0")
    /// Switch and slider knobs.
    public static let fillKnob = pair("#ffffff", "#fcfcf8")
    /// A switch that is off.
    public static let fillNeutral = pair("#acada8", "#72726e")
    /// A destructive menu item under the pointer.
    public static let fillDangerHighlight = pair("#ffe7e2", "#bd4a3026")
    /// The danger button.
    public static let fillDanger = pair("#e95d3d", "#bd4a30")

    // MARK: Lines (border/*)

    /// Panels, menus, cards, the rules between sections.
    public static let borderHairline = pair("#47432a33", "#ffffff26")
    /// Pill outlines, switch tracks, the chosen tab of a switch.
    public static let borderControl = pair("#d4d3ca", "#424242")
    /// Input fields, fainter than the hairline.
    public static let borderField = pair("#47432a1f", "#ffffff12")

    /// The ring round a focused control, quieter than `inkAccent` in both
    /// appearances (Thread DS WIP, 15 December 2026, in olive there).
    public static let borderFocus = pair("#9b72d6", "#b08be7")
    public static let borderFocusDanger = pair("#C4705D", "#CF8876")
    /// A field's own fill, and a field with a problem.
    public static let fillField = pair("#47432A08", "#FFFFFF08")
    public static let fillFieldDanger = pair("#FFE7E2", "#4A3934")

    // MARK: Twine's own (not in the collection)

    /// The pressed or hovered step of a fill that has no state of its own
    /// in the collection: a primary button under the pointer, and so on,
    /// a little toward the ground. The accent's goes darker, as the
    /// danger's does, so white words on it never get harder to read.
    public static let fillPrimaryHover = pair("#3f3f3e", "#d6d7d0")
    public static let fillAccentHover = pair("#9860df", "#9860df")
    public static let fillDangerHover = pair("#d8522f", "#a8412a")
    /// A hairline over colour the theme does not control: a swatch, a well, a
    /// thumbnail. Translucent so it reads on anything.
    public static let edge = pair("#0000001f", "#ffffff1f")
    /// `edge` under the pointer. On a control whose fill *is* a colour, the
    /// hairline is the only part that can answer a hover without lying.
    public static let edgeHover = pair("#00000052", "#ffffff52")
    /// The stand-in shape that plays each preset in the preset picker, on
    /// its tile.
    public static let previewShape = pair("#acada8", "#dcdcd8")
    /// The selection over a picture. A picture does not change with the
    /// appearance, so it is one colour in both, which reads on white and on
    /// black (`inkAccent`'s dark value, a pale purple, would vanish on white).
    public static let canvasAccent = Color(red: 0xA7 / 255, green: 0x70 / 255, blue: 0xF0 / 255)
    /// Smart guides and equal-spacing marks while something snaps.
    public static let guide = Color(red: 0xF2 / 255, green: 0x4E / 255, blue: 0x6B / 255)
    /// A timeline bar that is not selected: a little lighter than the
    /// strong highlight it was (the user's request, 11 December 2026),
    /// paler in light and brighter in dark.
    public static let timelineBar = pair("#56512e14", "#ffffff33")
    /// A selected timeline bar: the accent, paler in light and deeper in
    /// dark, standing off the ground as much as Twine's olive one does.
    public static let timelineBarSelected = pair("#b999eb", "#8153bc")
    /// A selected row: the accent mixed into the sunken ground, the strong
    /// shade and a faint one, as far from the ground as Twine's.
    public static let timelineRowSelected = pair("#dad2e9", "#3f3352")
    public static let timelineRowSelectedFaint = pair("#e8e4f0", "#2d2835")
    /// A timeline scene's own colour: its span bar and the line down its
    /// rows, apart from the action bars' highlight.
    public static let timelineScene = pair("#acada8", "#5d5d58")
    /// Where each of a scene's actions runs, shown faintly inside its bar.
    public static let timelineSceneRun = pair("#ffffff73", "#ffffff2e")
    /// Text drawn on a white fill, such as a slider readout once the fill
    /// reaches it.
    public static let textOnFill = Color(white: 0.32)
    /// The small bar on a pill that says it can be dragged.
    public static let grip = Color(white: 0.72)
    /// Behind numbers laid over artwork.
    public static let badge = Color.black.opacity(0.55)
    /// The canvas's handles and points and a timeline bar's trim handles:
    /// white, so they read over artwork of any colour.
    public static let handle = Color.white
    /// The ring round the colour picker's markers, and its soft shadow,
    /// together readable on any colour.
    public static let pickerRing = Color.white
    public static let pickerRingShadow = Color.black.opacity(0.3)
    /// Over the ruler and the tracks after the composition ends.
    public static let pastTheEnd = pair("#47432a0d", "#00000038")
    /// The checkerboard that stands for transparency: its two greys and
    /// the side of a square.
    public static let checkerDark = Color(white: 0.42)
    public static let checkerLight = Color(white: 0.52)
    public static let checkerCell: CGFloat = 8

    /// A dividing line, and the cards' header rows under which one runs.
    /// Every line is half a point, never one (the re-DS page's first
    /// rule): a single pixel on the Mac's screens.
    /// floating cards (the easing card, popups) and the larger sheets
    /// (Version History, Keyboard Shortcuts).
    public static let hairline: CGFloat = 0.5
    public static let cardHeader: CGFloat = 34
    public static let sheetHeader: CGFloat = 38
    /// Extra space between the lines of running text in a sheet (Version
    /// History's points): 11 pt text at about 155% of its size, 17 pt lines
    /// where the system font's own are 14 (measured on screen).
    public static let readingLineSpacing: CGFloat = 3
    /// The steps of running text in a sheet, from the smallest: between two
    /// points, and a heading and its first; between sections; a build's
    /// title and what it says; one build and the next.
    public static let readingItemGap: CGFloat = 10
    public static let readingSectionGap: CGFloat = 22
    public static let readingTitleGap: CGFloat = 14
    public static let readingBlockGap: CGFloat = 44
    /// How much of the window's height a card for reading takes (the
    /// version history).
    public static let readingCardHeight: CGFloat = 0.88
    /// Version History's two columns: the builds down the left, and the
    /// chosen build's notes, as wide as the card was when it had only
    /// them; and the room a build's number takes in its row.
    public static let readingSidebar: CGFloat = 220
    public static let readingColumn: CGFloat = 600
    /// The pill holding a build's number before its name.
    public static let readingNumberPill: CGFloat = 28
    public static let readingNumberPillHeight: CGFloat = 16
    /// Keyboard Shortcuts' card: its groups down the left, as wide as
    /// Version History's builds, the chosen group's keys on the right, and
    /// how tall it is (the longest group, On the canvas, fits).
    public static let shortcutsColumn: CGFloat = 400
    public static let shortcutsHeight: CGFloat = 600
    /// How far a sheet's close button sits in from the right: as far as it
    /// sits down from the top, so the cross reads as tucked into the corner.
    /// The sheet's own side inset left it twice as far in as down.
    public static let sheetCloseInset: CGFloat = (sheetHeader - control) / 2
    /// The bar on a slider's or a switch's pill that says it drags.
    public static let gripWidth: CGFloat = 2
    public static let gripHeight: CGFloat = 10
    public static let radiusGrip: CGFloat = 1
    /// Round a menu's items, and round the anchor picker's dots.
    public static let menuPad: CGFloat = 4
    /// A menu's group label: its height, the words sitting at its foot.
    public static let menuLabel: CGFloat = 26
    /// A row's small icon buttons (eye, lock, a field's clear button), and
    /// the layers panel's disclosure chevron.
    public static let rowIconButton: CGFloat = 24
    /// A small square glyph button in a panel: a section's add, a row's eye
    /// and remove. 24 square and 8 round, its 16-point icon 4 in.
    public static let iconButton: CGFloat = 24
    public static let disclosure: CGFloat = 16
    /// How far above and below an edge it can be grabbed to resize.
    public static let resizeEdge: CGFloat = 6
    /// The small shadow under a switch's or slider's knob.
    public static let knobShadow = Color.black.opacity(0.12)
    /// The shadow under every floating card: the re-DS page's two, a wide
    /// soft one (`shadowRadius`, `shadowY`) and a near one (`shadowNear...`),
    /// each black at 10% (heavier in dark, where it would not show).
    public static let shadow = pair("#0000001a", "#0000004d")
    public static let shadowRadius: CGFloat = 7.5
    public static let shadowY: CGFloat = 10
    public static let shadowNearRadius: CGFloat = 3
    public static let shadowNearY: CGFloat = 4

    /// How strongly surfaces take their grain. 1 is the artwork as drawn.
    public static let grain: Double = 1

    // MARK: Sizes (size/*)

    /// Every pressable thing in a panel is this tall: fields and list rows
    /// are 28 high and 8 round.
    public static let control: CGFloat = 28
    /// How far typed text is lifted in its box, in screen pixels: AppKit's
    /// text field sets its line about half a point lower than a label, so
    /// a number looked low beside a menu's word (a whole pixel on a 1x
    /// screen).
    public static let fieldTextLift: CGFloat = 1
    /// A button with a word on it: a pill this tall.
    public static let button: CGFloat = 32
    /// Tools and other mode switches: the big square button.
    public static let modeButton: CGFloat = 32
    /// The box an icon is drawn in: 16 points with a 1.3 line.
    public static let icon: CGFloat = 16
    /// The grid icon artwork is drawn on.
    public static let iconGrid: CGFloat = 24
    /// An icon's line, on its grid: it scales with the icon, so a 16 pt icon
    /// draws a 1.3 pt line (the re-DS page's rule) and a 20 pt one 1.6. The
    /// artwork is drawn at 1.5; the app draws it heavier.
    public static let iconStroke: CGFloat = 1.95
    /// The tick in a checkbox, a little heavier than other icons.
    public static let checkStroke: CGFloat = 2.56
    public static let panelRow: CGFloat = 28
    /// A row in a list you move about in: Home's sidebar, the layers panel,
    /// the template groups. 32, a little taller than the re-DS page's 28
    /// (the user's choice, 11 December 2026, for more room above and below
    /// each row's words).
    public static let listRow: CGFloat = 32
    public static let barRow: CGFloat = 40
    /// The box of a check mark.
    public static let checkbox: CGFloat = 14
    /// Slider tracks.
    public static let track: CGFloat = 26
    /// A switch: its pill and the knob inside it, 2 in from its ends.
    public static let switchWidth: CGFloat = 32
    public static let switchHeight: CGFloat = 20
    public static let switchKnob: CGFloat = 16
    /// A picture's thumbnail in the inspector: as tall as two rows of
    /// controls with the gap between them.
    public static let pictureWell: CGFloat = panelRow + 4 + 6 + button

    /// A gradient stop's marker on the inspector's gradient bar, and the
    /// picked one's, taller so it reads as picked without colour.
    public static let gradientMarker: CGFloat = 10
    public static let gradientMarkerPicked: CGFloat = 16
    /// The picked gradient stop's place, beside the gradient bar.
    public static let stopField: CGFloat = 52
    /// The card the anchor button raises, and a dot of the nine on the button.
    public static let anchorCard: CGFloat = 132
    public static let anchorDot: CGFloat = 3
    /// Home's search field and sort menu, beside the New buttons.
    public static let homeSearch: CGFloat = 168
    public static let homeSort: CGFloat = 112
    /// The band under the tab bar that holds Home's titles, each centred
    /// in it.
    public static let homeTitleBand: CGFloat = 76
    /// The strip at Home's foot, under a line: the sidebar's Settings row
    /// and, on Settings, the Version History button, centred in it. They
    /// share it so the lines over the two meet (the re-DS Home's foot, 46).
    public static let homeFoot: CGFloat = 46
    /// The re-DS Home's sidebar (11 December 2026): its rows sit this far in
    /// from its sides, 28 high and 8 round, their icon and words a further
    /// `homeRowPad` in, `homeSidebarIconGap` apart, the rows
    /// `homeSidebarGap` apart. The lines across it keep its whole width.
    public static let homeSidebarInset: CGFloat = 8
    public static let homeRowPad: CGFloat = 10
    /// The space between one sidebar row's fill and the next. Half of it
    /// is inside each row, so the pointer is always over one of them.
    public static let homeSidebarGap: CGFloat = 2
    /// The icon at the head of a sidebar row.
    public static let homeSidebarIcon: CGFloat = 16
    /// Between a sidebar row's icon and its words.
    public static let homeSidebarIconGap: CGFloat = 8
    /// Twine's symbol before the wordmark there: as tall as its capitals.
    public static let homeSymbol: CGFloat = 16
    /// The wordmark's and the shelf's titles.
    public static let homeTitle: CGFloat = 22
    /// The layers panel's project name and its Layers heading: this far in
    /// from the panel's side (the re-DS editor), past its rows' inset.
    public static let layersHeadInset: CGFloat = 20
    /// The shelf's inset from its sides and between its cards.
    public static let homeMargin: CGFloat = 24
    /// Each half of Home's Cards or List switch.
    public static let homeViewTab: CGFloat = 76
    /// Between the header's groups of controls (order and view, then
    /// Create new).
    public static let homeHeaderGap: CGFloat = 20
    /// A project card (the re-DS page's Twine / Project card): at least
    /// this wide, its picture inset `homeCardPad`, the words under it
    /// `homeCardGap` below and a further `homeRowPad` in, `homeCardFoot` of
    /// foot, its picture 16 by 9.
    public static let homeCard: CGFloat = 306
    public static let homeCardPad: CGFloat = 6
    public static let homeCardGap: CGFloat = 14
    public static let homeCardFoot: CGFloat = 16
    public static let homeThumbAspect: CGFloat = 16 / 9
    /// The faint shadow under a card lying on the ground.
    public static let cardShadow = Color.black.opacity(0.06)
    /// The Prod tag beside a project's name: a pill on the strong
    /// highlight.
    public static let latestTag: CGFloat = 15
    /// The New project tab's page (9 December 2026): its column (the ⌘K
    /// card's width, as its search field is that card's), how far
    /// down it starts, its two option tiles, a recent project's row and
    /// the picture in it.
    public static let newTabColumn: CGFloat = searchWidth
    public static let newTabTop: CGFloat = 128
    public static let newTabTile: CGFloat = 104
    public static let newTabThumb: CGFloat = 120
    /// Home as a list: a line's picture, and the room its date takes.
    public static let homeListThumb: CGFloat = 64
    public static let homeListDate: CGFloat = 88
    /// The opacity joined to a fill's or stroke's hex on its one row.
    public static let paintOpacity: CGFloat = 54

    /// The tab bar along the window's top (8 December 2026): its height, the
    /// traffic lights' place in it from the left, and the room left for them
    /// before Home's tab.
    public static let tabBarHeight: CGFloat = barRow
    public static let trafficLightsInset: CGFloat = 20
    /// The lights end 74 in (three 14 wide, 20 apart, from 20), and the
    /// same 20 is left after them as before them.
    public static let tabBarLead: CGFloat = 94
    /// A tab is as tall as the bar, parted from the next by a hairline, and
    /// as wide as its name (up to `tabWidestName` of it) with `tabPad`
    /// before it and room after for the close button that hovering shows.
    /// Home's tab, the plus and search are `tabSquare` wide.
    public static let tabSquare: CGFloat = barRow
    public static let tabWidestName: CGFloat = 180
    /// The least of a name a tab keeps when there are more tabs than fit.
    public static let tabNarrowestName: CGFloat = 24
    public static let tabPad: CGFloat = 14
    public static let tabClose: CGFloat = 18
    /// The dot before the name of a project tagged Production.
    public static let tabDot: CGFloat = 6

    // MARK: Radii (radius/*)

    /// Pop-ups (the fill card, the easing card, the stroke and text
    /// settings): 12 round. A pop-up's header is `cardHeader` (34) tall,
    /// its title `panelPad` in and its close button `popupCloseInset` from
    /// the right; its body is padded `panelPad` and `popupFoot` below, its
    /// parts `popupGap` apart.
    public static let radiusPanel: CGFloat = 12
    public static let popupCloseInset: CGFloat = 6
    public static let popupFoot: CGFloat = 14
    public static let popupGap: CGFloat = 10
    /// Dialogs, the ⌘K search, the shortcuts, the export screen: 16 round,
    /// dialogs with 16 of padding and `dialogWidth` wide.
    public static let radiusDialog: CGFloat = 16
    public static let dialogPad: CGFloat = 16
    public static let dialogWidth: CGFloat = 384
    /// Over the window behind a dialog.
    public static let dialogScrim = pair("#0000001f", "#00000059")
    /// Fields, list rows, menu items and square icon buttons.
    public static let radiusControl: CGFloat = 8
    /// A key cap (menus, Keyboard Shortcuts): its height and least width,
    /// and its corners.
    public static let keyCap: CGFloat = 22
    public static let radiusKey: CGFloat = 6
    /// Tracks, trays, switches and buttons are pills: this is more than
    /// half of any of them.
    public static let radiusPill: CGFloat = 999
    public static let radiusTrack: CGFloat = radiusPill
    public static let radiusRow: CGFloat = 8
    public static let radiusTray: CGFloat = radiusPill
    /// Menus: 12 round with 4 of padding (`menuPad`).
    public static let radiusMenu: CGFloat = 12
    public static let radiusWell: CGFloat = 8
    public static let radiusSwatchMark: CGFloat = 2
    /// A bar in the timeline: an action's, or a scene's span.
    public static let radiusBar: CGFloat = 6

    /// A button's corner, scaled with its box so buttons of different sizes
    /// still look like one family.
    public static func radius(forButton size: CGFloat) -> CGFloat { max(radiusControl, size * 0.25) }

    // MARK: Spacing (space/*)

    /// The spacing scale: gaps and insets that have no role of their own,
    /// named by their size in points. Views take these in place of bare
    /// numbers, so every gap in the app is one of a known few (26 November
    /// 2026, when about two hundred were still written as numbers). A gap
    /// with a role (a panel's inset, a bar's, a tray's) has its own name
    /// below.
    public static let space1: CGFloat = 1
    public static let space2: CGFloat = 2
    public static let space3: CGFloat = 3
    public static let space4: CGFloat = 4
    public static let space5: CGFloat = 5
    public static let space6: CGFloat = 6
    public static let space7: CGFloat = 7
    public static let space8: CGFloat = 8
    public static let space10: CGFloat = 10
    public static let space12: CGFloat = 12
    public static let space14: CGFloat = 14
    public static let space16: CGFloat = 16
    public static let space20: CGFloat = 20
    public static let space44: CGFloat = 44

    /// Line weights: `hairline` (1) for edges and rules, `line` for outlines
    /// that must be seen (a focus ring, a drop target, the canvas's own
    /// handles), `lineHeavy` for marks and rings, `lineShade` for the dark
    /// line under a gradient's.
    public static let line: CGFloat = 1.5
    public static let lineHeavy: CGFloat = 2
    public static let lineShade: CGFloat = 3

    /// Icon boxes smaller than `icon`: in rows and lists, and the smallest,
    /// for ticks and chevrons.
    public static let iconRow: CGFloat = 16
    public static let iconSmall: CGFloat = 13
    /// The tooltip ("Thread / Tooltip, small"): it shows half a second after
    /// the pointer comes onto a control (at once when the pointer left a
    /// showing one under `tipCarry` ago), 2 from it, 6 round, with a pointer
    /// 10 wide and 5 high in its edge.
    public static let tipDelay: TimeInterval = 0.5
    public static let tipCarry: TimeInterval = 0.5
    public static let tipFade: TimeInterval = 0.12
    public static let tipGap: CGFloat = 2
    public static let radiusTip: CGFloat = 6
    public static let tipPointerWidth: CGFloat = 10
    public static let tipPointerHeight: CGFloat = 5
    /// How far a field's tooltip may hang over the field's start before it
    /// starts where the field does instead, and how near a window's edge
    /// any tooltip may come.
    public static let tipReach: CGFloat = 10
    public static let tipMargin: CGFloat = 4
    /// The small swatches a closed Selection colours section shows in its
    /// header, as Figma's do.
    public static let swatchPeek: CGFloat = 16


    /// What every panel insets its contents by.
    public static let panelPad: CGFloat = 12
    /// The inspector's button column, one button wide, and the gap before
    /// it. A button that acts on a row sits in it, level with the row, and
    /// that row's controls stop short of it (the user's grid, 28 September
    /// 2026); rows without a button take the whole width (30 November 2026).
    public static let columnGap: CGFloat = 6
    public static let rowGutter: CGFloat = iconButton + columnGap
    /// How far a small button's box sits from the panel's right edge: closer
    /// than `panelPad`, because the box is wider than its glyph. Section
    /// headers' add and remove buttons and the button column share it, so
    /// every button in the inspector lines up.
    public static let buttonInset: CGFloat = panelPad - 4
    /// Card to window edge.
    public static let floatInset: CGFloat = 8
    /// Card to card.
    public static let floatGap: CGFloat = 8
    /// Inside a tray of mode buttons.
    public static let trayPad: CGFloat = 2
    /// Inside the bottom bar.
    public static let barPad: CGFloat = 6
    public static let barGap: CGFloat = 4
    /// Between the timeline's play controls.
    public static let transportGap: CGFloat = 0
    /// The timeline's play controls: smaller than other bar buttons.
    public static let transportButton: CGFloat = 28
    public static let transportIcon: CGFloat = 16
    public static let rowGap: CGFloat = 4
    /// The thickness of a progress bar.
    public static let progressBar: CGFloat = 4
    /// The ring a notice shows while work is under way, and its line.
    public static let loader: CGFloat = 14
    public static let loaderLine: CGFloat = 2

    // MARK: Widths (width/*)

    public static let panelWidth: CGFloat = 232
    public static let labelWidth: CGFloat = 58
    /// The Text section's right-hand column (size, and Auto or Fixed), so
    /// the weight menu and the alignment tray get the rest.
    public static let textSideColumn: CGFloat = 76
    public static let cardWidth: CGFloat = 240
    /// The Text settings' Details: how tall its preview of the words is,
    /// the type size they are drawn at (smaller when they do not fit), and
    /// how tall its list of features grows before it scrolls.
    public static let featurePreviewHeight: CGFloat = 72
    public static let featurePreviewType: CGFloat = 32
    public static let featureListHeight: CGFloat = 336
    /// How tall the easing card's grid of tiles is before it scrolls.
    public static let easingGridHeight: CGFloat = 468
    public static let menuMinWidth: CGFloat = 168

    /// The ⌘K search card: its width, how far down the window it sits, its
    /// search row, a result's row, the tallest its list grows before it
    /// scrolls, and a project's picture in a row.
    public static let searchWidth: CGFloat = 560
    /// The magnifying glass in a search field.
    public static let searchIcon: CGFloat = 18
    public static let searchTop: CGFloat = 96
    public static let searchField: CGFloat = 46
    public static let searchRow: CGFloat = 34
    public static let searchList: CGFloat = 392
    public static let searchThumb = CGSize(width: 36, height: 24)
    /// The box an icon sits in, in that place: the raised surface on a
    /// hairline, this round (Thread DS's search card).
    public static let radiusSearchThumb: CGFloat = 6
    /// Between two of the card's rows. Half of it is inside each row, so
    /// the pointer is always over one and the highlight never drops between
    /// them.
    public static let searchRowGap: CGFloat = 2
    /// Under a group's name in the card, before its first row.
    public static let searchHeadingGap: CGFloat = 8

    /// The bottom bar's full height: one bar row inside its padding.
    public static let barHeight: CGFloat = barRow + barPad * 2

    // MARK: Export panel

    /// The settings column down the panel's left: the layers panel's width,
    /// so its edge falls where the layers panel's does.
    public static let exportColumn: CGFloat = panelWidth
    /// The blue button that exports, in the panel and the inspector.
    public static let primaryButton: CGFloat = button
    /// The preview's play button.
    public static let previewButton: CGFloat = 40
    /// The gap between the preview and its controls.
    public static let previewGap: CGFloat = 24
    /// The project's name at the head of the panel.
    public static let exportTitle: CGFloat = 24
    /// The counter's type size, as a share of the preview area's height.
    public static let exportCounterShare: CGFloat = 0.36
    /// The onboarding card, as Flip's: its size, the panel down its left
    /// (the artwork takes the rest), the panel's inset, the title's size and
    /// the buttons at its foot.
    public static let onboardingCard = CGSize(width: 760, height: 540)
    public static let onboardingPanel: CGFloat = 290
    public static let onboardingPad: CGFloat = 24
    public static let onboardingTitle: CGFloat = 21
    public static let onboardingButton: CGFloat = button
    public static let onboardingFolderRow: CGFloat = 34
    /// The size the onboarding's artwork is drawn at, in its own pixels, and
    /// the folder's name in it: its type size and its baseline from the top,
    /// as the designer set it under the folder.
    public static let onboardingArtwork = CGSize(width: 746, height: 886)
    public static let onboardingFolderName: CGFloat = 38
    public static let onboardingFolderBaseline: CGFloat = 651
    public static let radiusCard: CGFloat = 12
    /// The home screen's Info card on a project: its width, which its
    /// thumbnail spans.
    public static let infoCardWidth: CGFloat = 340
    /// Home's New from Template screen: a panel of the groups beside a
    /// panel of the chosen group's tiles, each a picture of the template
    /// over its name, as many across as fit at this width or wider. The
    /// screen takes these shares of the window (the user's choice, 19
    /// October 2026).
    public static let templateGalleryWidthShare: CGFloat = 0.75
    public static let templateGalleryHeightShare: CGFloat = 0.8
    public static let templateTileWidth: CGFloat = 196
    public static let templateTileHeight: CGFloat = 240
    public static let templateTileGap: CGFloat = 16
    /// The name's inset from a tile's left and bottom.
    public static let templateTileInset: CGFloat = 16
    public static let templateGalleryPad: CGFloat = 20
    public static let templateGalleryHeader: CGFloat = 50
    public static let templateGalleryGap: CGFloat = 24
    /// The groups' panel, as wide as Home's sidebar.
    public static let templateSidebarWidth: CGFloat = panelWidth - floatInset * 2
    /// The Settings page's sections: the narrowest a column's rows may be
    /// (three columns side by side when the window has room, else two), a
    /// row's height, the icon tile at a row's left, the width of a menu or
    /// number at its right, the dashes between rows, and Version History's
    /// button.
    public static let settingsColumnMin: CGFloat = 320
    public static let settingsRow: CGFloat = 56
    /// Between a section's name or its last tile and the line over or
    /// under it.
    public static let settingsSectionPad: CGFloat = 24
    public static let settingsTile: CGFloat = 32
    public static let settingsTileIcon: CGFloat = 16
    public static let settingsControl: CGFloat = 150
    public static let settingsDash: [CGFloat] = [3, 3]
    public static let settingsButton: CGFloat = 140
    /// Under the onboarding card, darker while a page turns.
    public static let onboardingShadow = Color.black
    /// How the player and the counter trade places: cubic-bezier(0.5, 0, 0, 1).
    public static let exportEase = Animation.timingCurve(0.5, 0, 0, 1, duration: 0.8)
    /// How the counter slides from one number to the next, on the same curve.
    public static let counterEase = Animation.timingCurve(0.5, 0, 0, 1, duration: 0.4)
    /// The panel appearing and going.
    public static let exportFade = Animation.timingCurve(0.5, 0, 0, 1, duration: 0.35)
    /// The tool bar's hover highlight sliding from one tool to the next.
    public static let hoverGlide = Animation.timingCurve(0.5, 0, 0, 1, duration: 0.28)
    /// How long a highlight waits after the pointer leaves one tool before
    /// fading, so passing to the next slides it rather than fading it out and in.
    public static let hoverLinger: Double = 0.06
}

// MARK: - Type

/// The type styles, by their names in Figma. SF Pro throughout, at the
/// sizes Twine had before the re-DS design system (the user's choice, 11
/// December 2026: the re-DS page draws Inter at 13, which made the panels
/// read larger), except the display face on the home screen.
public enum ThemeFont {
    /// Every label, value, menu row and tool name.
    public static let label = Font.system(size: 11)
    /// What is current in a list (the sidebar's row, a project's name on
    /// its card): the label's size, a step heavier, as the re-DS rows are.
    public static let labelMedium = Font.system(size: 11, weight: .medium)
    /// Section headings and popup card titles.
    public static let labelStrong = Font.system(size: 11, weight: .semibold)
    /// Readout values and secondary lines.
    public static let caption = Font.system(size: 10)
    /// The unit letter inside a unit field.
    public static let unit = Font.system(size: 10, weight: .medium)
    /// What is typed into the ⌘K search card, and its results.
    public static let search = Font.system(size: 14)
    public static let searchResult = Font.system(size: 12)
    /// The document name.
    public static let title = Font.system(size: 13, weight: .semibold)
    /// A template's name on its tile on Home's New from Template screen.
    public static let tileName = Font.system(size: 13)
    /// The PROD tag beside a project's name on Home.
    public static let tag = Font.system(size: 8.5, weight: .medium)
    /// Tiny numbers on tiles and markers.
    public static let micro = Font.system(size: 8, weight: .medium)

    /// AA Bridge Slab, for the home screen's titles and the export panel's name
    /// (Light) and its counter (Extra Light). The value is the weight on the
    /// font's own axis, which runs from 100 (Thin) to 700 (Bold).
    public enum DisplayWeight: CGFloat, CaseIterable, Sendable {
        case light = 300
        case extraLight = 200
    }

    /// The display face. AA Bridge Slab is one variable font, set here to the
    /// weight and to the optical size matching the size it is drawn at, as a
    /// browser does, so large titles get its finer display cut. It ships
    /// inside this package's resource bundle and is registered with the
    /// process at first use rather than through the Info.plist, and is always
    /// made from that file, never looked up by name, as the name of its
    /// default instance is no weight Twine uses. If that fails, the system's
    /// serif shows, which costs a different-looking title rather than a crash.
    public static func display(_ size: CGFloat, _ weight: DisplayWeight = .light) -> Font {
        guard let font = nsFont(size, weight) else { return .system(size: size, weight: .light, design: .serif) }
        return Font(font as CTFont)
    }

    /// The widest digit of the display face at `size`, so a counter's
    /// digit keeps one width whichever digit shows.
    public static func displayDigitWidth(_ size: CGFloat, _ weight: DisplayWeight = .light) -> CGFloat {
        guard let font = nsFont(size, weight) else { return size * 0.62 }
        return (0...9).map { ("\($0)" as NSString).size(withAttributes: [.font: font]).width }.max() ?? size * 0.62
    }

    /// How tall the display face's figures stand at `size`, and how far to
    /// move a line of them down so the figures, not the line, sit centred in
    /// a box of that height.
    public static func displayFigures(_ size: CGFloat, _ weight: DisplayWeight = .light) -> (height: CGFloat, nudge: CGFloat) {
        guard let font = nsFont(size, weight) else { return (size * 0.72, 0) }
        // Measured down from the top of a line's box, which runs from the
        // ascender to the descender: the box's middle, and the middle of the
        // figures, which stand from the baseline to the cap height.
        let boxMiddle = (font.ascender - font.descender) / 2
        let figureMiddle = font.ascender - font.capHeight / 2
        return (font.capHeight, boxMiddle - figureMiddle)
    }

    /// The gap to add between lines so the display face sits on 130% leading.
    public static func displayLeading(_ size: CGFloat) -> CGFloat {
        guard let font = nsFont(size, .light) else { return size * 0.3 }
        let natural = font.ascender - font.descender + font.leading
        return max(0, size * 1.3 - natural)
    }

    /// The display face at `size` and `weight`, or nil when it could not be
    /// loaded.
    private static func nsFont(_ size: CGFloat, _ weight: DisplayWeight) -> NSFont? {
        guard let face else { return nil }
        // The axes by their four-letter tags, which Core Text keys by number.
        // The optical size axis runs from 16 to 144.
        let wght = 0x7767_6874, opsz = 0x6F70_737A
        let variation = [wght: weight.rawValue, opsz: min(max(size, 16), 144)] as CFDictionary
        let set = CTFontDescriptorCreateWithAttributes([kCTFontVariationAttribute: variation] as CFDictionary)
        return CTFontCreateCopyWithAttributes(face, size, nil, set) as NSFont
    }

    /// Core Text fonts never change once made, so one is safe to share.
    nonisolated(unsafe) private static let face: CTFont? = {
        guard let url = Bundle.module.url(forResource: "AABridgeSlab", withExtension: "ttf", subdirectory: "Fonts"),
              CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil),
              let found = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let first = found.first
        else { return nil }
        return CTFontCreateWithFontDescriptor(first, 12, nil)
    }()
}

extension View {
    /// The display face at 130% leading, in one call.
    public func displayTitle(_ size: CGFloat) -> some View {
        font(ThemeFont.display(size)).lineSpacing(ThemeFont.displayLeading(size))
    }
}
