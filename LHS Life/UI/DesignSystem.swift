//
//  DesignSystem.swift
//  LaSalle Schedule
//
//  Single source of truth for all visual constants: colors, typography,
//  spacing, corner radii, and animation curves.
//  Import this in every view file.
//

import SwiftUI

extension EnvironmentValues {
    /// True while the app shows the iPad rail layout rather than the phone
    /// layout. Set once in AppTabContainer, from the width class, so views
    /// follow the layout on screen instead of asking what device this is.
    @Entry var usesRailLayout = false
    /// The screen's top safe area, measured at the app's root (inside the
    /// header it always reads 0). Near 0 on iPhone Duo's outer display,
    /// whose status bar runs down the side.
    @Entry var screenTopInset: CGFloat = 60
}

// MARK: - Colors

extension Color {
    // Backgrounds
    static let lsBackground     = Color(light: "#F2F3F7", dark: "#0A0C10")  // Page canvas
    static let lsSurface        = Color(light: "#FFFFFF", dark: "#13161C")  // Card / sheet background
    static let lsSurfaceRaised  = Color(light: "#F7F8FA", dark: "#1C2029")  // Elevated card
    static let lsBlock          = Color(light: "#FFFFFF", dark: "#1C2029")  // Period and event cards in the day grid

    // LaSalle brand
    static let lsBlue           = Color(light: "#2F5FC4", dark: "#3A6FD8")  // Royal blue (deepened for light-mode contrast on white)
    static let lsGold           = Color(light: "#A8790A", dark: "#F5B800")  // LaSalle gold (darkened — pure gold on white reads low-contrast)
    static let lsSlash          = Color(light: "#F5B800", dark: "#F5B800")  // Full gold in both modes, always under black text: the slant motif (LSSlant)

    // Text
    static let lsPrimary        = Color(light: "#0A0C10", dark: "#FFFFFF")  // Flips: near-black on light, white on dark
    static let lsSecondary      = Color(light: "#5B6472", dark: "#8A93A8")
    static let lsTertiary       = Color(light: "#9AA1AF", dark: "#4A5168")

    // Semantic
    static let lsDestructive    = Color(light: "#D64545", dark: "#FF6B6B")
    static let lsSuccess        = Color(light: "#1F9968", dark: "#34C78A")
    static let lsOrange         = Color(light: "#C9691F", dark: "#FB923C")
    static let lsPurple         = Color(light: "#6425C4", dark: "#7C3AED")
    static let lsRose           = Color(light: "#B8368A", dark: "#F472B6")  // Visual & Performing Arts
    static let lsTeal           = Color(light: "#0E8C7A", dark: "#2DD4BF")  // Counseling/Guidance

    // MARK: Palette color → SwiftUI Color
    // NOTE: period colors (ColorPalette) are a separate palette, one fixed
    // color per period number — not part of the light/dark token system
    // above. They read the same in either appearance, the way a label-maker's
    // colors don't change with the room lighting.
    static func paletteColor(at index: Int) -> Color {
        Color(hex: ColorPalette.color(at: index).hex)
    }

    static func paletteColor(for config: PeriodConfig) -> Color {
        Color(hex: ColorPalette.color(at: config.colorIndex).hex)
    }

    // MARK: Hex init (fixed, non-adaptive — same color in light and dark)
    init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: h).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255
        let g = Double((int >> 8)  & 0xFF) / 255
        let b = Double(int         & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }

    // MARK: Dynamic init — resolves differently per system appearance.
    // This is what actually makes a token "light-mode ready": the plain
    // hex init above always returns the same fixed color regardless of
    // system appearance; this one picks between two hex values based on
    // the active UITraitCollection at render time.
    init(light: String, dark: String) {
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        })
    }
}

private extension UIColor {
    convenience init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: h).scanHexInt64(&int)
        let r = CGFloat((int >> 16) & 0xFF) / 255
        let g = CGFloat((int >> 8)  & 0xFF) / 255
        let b = CGFloat(int         & 0xFF) / 255
        self.init(red: r, green: g, blue: b, alpha: 1)
    }
}

// MARK: - Typography

extension Font {
    // Display — large headers, time remaining
    static let lsDisplay     = Font.system(size: 34, weight: .bold,   design: .rounded)
    static let lsTitle       = Font.system(size: 22, weight: .bold,   design: .rounded)
    static let lsHeadline    = Font.system(size: 17, weight: .semibold, design: .rounded)
    static let lsBody        = Font.system(size: 15, weight: .regular, design: .rounded)
    static let lsCaption     = Font.system(size: 12, weight: .medium,  design: .rounded)
    static let lsLabel       = Font.system(size: 11, weight: .semibold, design: .rounded)
}

// MARK: - Spacing

enum LS {
    static let xs:   CGFloat = 4
    static let sm:   CGFloat = 8
    static let md:   CGFloat = 16
    static let lg:   CGFloat = 24
    static let xl:   CGFloat = 32
    static let xxl:  CGFloat = 48

    // Corner radii
    static let radiusSm:  CGFloat = 8
    static let radiusMd:  CGFloat = 14
    static let radiusXl:  CGFloat = 28

    // Tab bar
    static let tabBarHeight: CGFloat = 56

    // Legacy (pre-iOS 26) iPhone dock. Shared by PhoneTabDock and
    // HomeworkFAB — the two sit on one row and must resolve to the same
    // height, so the number lives here rather than being typed twice.
    static let dockHeight: CGFloat = 64
    /// A header button's tap area: the system's iOS 26 glass toolbar height
    /// (measured against Reminders), and square, so a lone button's glass is a
    /// circle and the avatar sits concentric with its capsule's rounded end.
    static let toolbarButtonWidth: CGFloat = 44
    static let toolbarButtonHeight: CGFloat = 44

    // Floating-surface shadow (legacy dock, homework FABs). Deliberately
    // shallow: these sit on a light #F2F3F7 canvas where a 0.4-opacity
    // 24pt shadow reads as a smudge, not elevation.
    static let shadowOpacity: Double  = 0.12
    static let shadowRadius:  CGFloat = 10
    static let shadowY:       CGFloat = 3

    // Chromatic shadow — a floating surface casts in its OWN hue, not
    // neutral black. This is the core of the depth pass: a blue FAB over a
    // near-black canvas casting a gray shadow reads as a sticker; casting a
    // faint blue one reads as an object with light behind it.
    //
    // 0.18 is deliberate. The original code used 0.4, which bloomed into a
    // visible halo; pure black reads dead. 0.18 is felt, not seen.
    static let tintShadowOpacity: Double  = 0.18
    static let tintShadowRadius:  CGFloat = 12
    static let tintShadowY:       CGFloat = 4

    /// The glow under every block in the day grid: tighter than the general
    /// tint shadow, so stacked periods don't bleed into each other.
    static let blockGlowOpacity: Double  = 0.26
    static let blockGlowRadius:  CGFloat = 6
    static let blockGlowY:       CGFloat = 2

    // Card surface treatment. The hairline is what stops a card from
    // dissolving into the canvas when the fill difference is only a few
    // percent — it's doing more work here than the shadow is.
    // HomeworkPopup's card border uses these.
    static let hairlineOpacity: Double  = 0.08
    static let hairlineWidth:   CGFloat = 0.5


    // Standard height for inline pill/chip controls (class selector,
    // priority selector, due date selector, Settings' Grad Year and Live
    // Activities chips). Explicit height rather than matching padding,
    // since these controls use different font sizes — matching padding
    // alone doesn't reliably produce matching visual height across them.
    static let chipHeight: CGFloat = 32
}

// MARK: - Animation

extension Animation {
    static let lsSpring  = Animation.spring(response: 0.38, dampingFraction: 0.78)
    static let lsSnappy  = Animation.spring(response: 0.28, dampingFraction: 0.85)
    static let lsFade    = Animation.easeInOut(duration: 0.18)
}

// MARK: - View Modifiers

/// Chromatic drop shadow tinted by the content's own color.
struct LSTintShadow: ViewModifier {
    let tint: Color
    var opacity: Double = LS.tintShadowOpacity
    func body(content: Content) -> some View {
        content.shadow(
            color: tint.opacity(opacity),
            radius: LS.tintShadowRadius,
            y: LS.tintShadowY
        )
    }
}

/// The card behind a period or timed event in the day grid: one opaque,
/// neutral surface for every block, so color lives only in the block's bar
/// and title. The schedule recedes and nothing shows through overlaps.
/// The light a day-grid block casts on the page. Drawn in a layer of its own,
/// beneath every block, by a copy of the block's shape that the opaque card
/// above then covers. So each block is a plate floating at the same height:
/// glows pool and mix on the page, but never fall across a neighboring card.
struct LSBlockGlow: View {
    let color: Color
    var cornerRadius: CGFloat = 5

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(color)
            // Tucked inside the card, so the caster's own edge never peeks out.
            .padding(1)
            .modifier(LSBlockGlowShadow(tint: color))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct LSBlockGlowShadow: ViewModifier {
    let tint: Color

    func body(content: Content) -> some View {
        content.shadow(
            color: tint.opacity(LS.blockGlowOpacity),
            radius: LS.blockGlowRadius,
            y: LS.blockGlowY
        )
    }
}

/// Pressing a day-grid block dyes the whole plate in its own color, instead
/// of the plain style's dimming: the block stays solid and lights up.
struct LSBlockPressStyle: ButtonStyle {
    let color: Color
    var cornerRadius: CGFloat = 5

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(color.opacity(configuration.isPressed ? 0.3 : 0))
                    .allowsHitTesting(false)
            }
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct LSBlockSurface: ViewModifier {
    var cornerRadius: CGFloat = 5

    func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.lsBlock)
                .overlay { LSBlockSheen(cornerRadius: cornerRadius) }
        }
    }
}

/// Light falling on a plate. A bevel just inside the rim (lit along the top,
/// shaded along the bottom), plus one broad, soft wash: in dark mode, light
/// from the upper left; in light mode, which can't light a white card, its
/// inverse, a faint shade pooling in the lower left.
struct LSBlockSheen: View {
    var cornerRadius: CGFloat = 5
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous) }

    /// The lit top edge in dark mode. Below about 9% it stops separating
    /// cards that touch.
    private static let bevelLight: Double = 0.09

    var body: some View {
        ZStack {
            if dark { broadLight } else { broadShade }
            bevel
        }
        .allowsHitTesting(false)
    }

    /// Dark mode: one large, very soft light from the upper left, a faint
    /// bounce in the lower right.
    private var broadLight: some View {
        GeometryReader { g in
            let reach = max(g.size.width, g.size.height)
            ZStack {
                RadialGradient(colors: [.white.opacity(0.07), .clear],
                               center: .topLeading, startRadius: 0, endRadius: reach)
                RadialGradient(colors: [.white.opacity(0.03), .clear],
                               center: .bottomTrailing, startRadius: 0, endRadius: reach * 0.4)
            }
        }
        .clipShape(shape)
    }

    /// Light mode: the wash's inverse, a faint shade pooling in the lower left.
    private var broadShade: some View {
        GeometryReader { g in
            RadialGradient(colors: [.black.opacity(0.04), .clear],
                           center: .bottomLeading, startRadius: 0,
                           endRadius: max(g.size.width, g.size.height))
        }
        .clipShape(shape)
    }

    /// Lit just inside the top edge, shaded just inside the bottom. On cards
    /// that touch, this is also what keeps them two plates.
    private var bevel: some View {
        shape.inset(by: 0.75)
            .stroke(LinearGradient(colors: [dark ? .white.opacity(Self.bevelLight) : .black.opacity(0.05),
                                            .clear,
                                            .black.opacity(dark ? 0.20 : 0.08)],
                                   startPoint: .top, endPoint: .bottom), lineWidth: 1.25)
    }
}

extension Color {
    /// Black or white, whichever reads on this color in the given appearance.
    /// For text on a solid colored fill, like an all-day event.
    func lsReadableText(in scheme: ColorScheme) -> Color {
        let ui = UIColor(self).resolvedColor(with: UITraitCollection(
            userInterfaceStyle: scheme == .dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.55 ? .black : .white
    }
}

/// Inverse of the sphere treatment — dark rim above, light below, so the
/// shape reads as pressed into the surface rather than sitting on it.
/// Used for day chips in the week strip and month grid, where a raised
/// treatment would compete with the event blocks that genuinely float.
///
/// Toned back from 0.32/0.10 — at that strength the rim read as a drawn
/// outline rather than as shading, and a grid of 35 of them turned into
/// visible ornament. Still present, just no longer the loudest thing in
/// the cell.
struct LSRecessedCircle: ViewModifier {
    var strength: Double = 1.0
    func body(content: Content) -> some View {
        content.overlay {
            Circle().strokeBorder(
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.20 * strength),
                        Color.white.opacity(0.06 * strength)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
        }
    }
}

// MARK: - Toolbar chrome

/// Standard toolbar glyph button. Consolidates the iPhone and iPad bars,
/// which had drifted: both hand-rolled the same Button + 17pt Image +
/// foregroundStyle + tint + disabled + 0.35-opacity stack, and iPad's had
/// picked up an accent-color branch iPhone's never had.
///
/// Tint defaults to lsPrimary — black in light, white in dark — and is NOT
/// derived from Color.accentColor. On macOS (and "Designed for iPad" running
/// on Apple silicon) accentColor resolves to the user's system-wide accent,
/// so an accent-tinted glyph turns pink or graphite on someone else's Mac and
/// stops matching the app at all.
struct LSToolbarButton: View {
    /// An SF Symbol name, or with `asset` set, the name of one of our own
    /// drawn icons (the 30-point tab icon set).
    let systemName: String
    var asset = false
    var enabled: Bool = true
    var tint: Color = .lsPrimary
    let action: () -> Void

    init(systemName: String, enabled: Bool = true, tint: Color = .lsPrimary, action: @escaping () -> Void) {
        self.systemName = systemName
        self.enabled = enabled
        self.tint = tint
        self.action = action
    }

    init(image: String, enabled: Bool = true, tint: Color = .lsPrimary, action: @escaping () -> Void) {
        self.init(systemName: image, enabled: enabled, tint: tint, action: action)
        self.asset = true
    }

    @ViewBuilder private var icon: some View {
        if asset {
            Image(systemName).resizable().renderingMode(.template).scaledToFit()
                .frame(width: 26, height: 26)
        } else {
            Image(systemName: systemName).font(.system(size: 20, weight: .regular))
        }
    }

    var body: some View {
        Button(action: action) {
            icon
                .foregroundStyle(tint)
                .frame(width: LS.toolbarButtonWidth, height: LS.toolbarButtonHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tint(tint)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }
}

/// The glass capsule that header buttons sit in. A nav bar used to supply
/// this; the header is a plain view, so it asks for the same material itself.
struct LSHeaderCapsule<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        // No end padding: each end button's center must sit exactly a
        // radius in from the capsule's end to be concentric with it.
        let row = HStack(spacing: 4) { content() }
        if #available(iOS 26, *) {
            row.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            row.background(.ultraThinMaterial, in: Capsule())
        }
    }
}

/// Groups header capsules into one glass container on iOS 26, so they're
/// rendered and sampled together the way a system toolbar's groups are.
struct LSGlassGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer { content() }
        } else {
            content()
        }
    }
}

/// Sizes for LSSlantIcon: one of our icons with a slant behind its right
/// half, on Settings' rows and Sports' section headers. The slant starts at the icon's middle and is centered on it vertically, so it
/// reads as the icon's filled right side carried past it, like a slightly
/// misregistered print. (Tried: a slant spilling out on both sides, and one
/// larger all round, which shrank the icon back into a badge.)
enum LSSlantMark {
    static let icon: CGFloat = 26
    static let start: CGFloat = icon / 2
    static let width: CGFloat = 22
    static let height: CGFloat = 22
    /// Icon plus the slant past it: the width a row's mark takes up.
    static var markWidth: CGFloat { start + width }
    /// Subtle on purpose: the icon leads, the slant just marks the row. A
    /// step off the background either way: dark grey in dark mode, light
    /// grey in light mode.
    static let color = Color(light: "#D3D6DE", dark: "#3D3D3D")
}

/// One of our own icons in the text color (white in dark mode, near black
/// in light), with a grey slant behind its right half: Settings' rows and
/// Sports' section headers. It was white in both until Nov 27, which left
/// the icon's left half invisible on the light background. Our icons are filled on the right, and the slant
/// echoes that, set off to the right like a slightly misregistered print.
struct LSSlantIcon: View {
    let asset: String

    var body: some View {
        ZStack(alignment: .leading) {
            LSSlant()
                .fill(LSSlantMark.color)
                .frame(width: LSSlantMark.width, height: LSSlantMark.height)
                .offset(x: LSSlantMark.start)
            Image(asset)
                .resizable()
                .renderingMode(.template)
                .scaledToFit()
                .foregroundStyle(Color.lsPrimary)
                .frame(width: LSSlantMark.icon, height: LSSlantMark.icon)
        }
        .frame(width: LSSlantMark.markWidth,
               height: max(LSSlantMark.icon, LSSlantMark.height),
               alignment: .leading)
    }
}

/// The app's one straight-line motif, borrowed from Sports' diagonals: a
/// parallelogram leaning right. It marks the selected and current day, the
/// Now pill and Sports' countdown, so Events and Sports share a shape
/// without either copying the other.
struct LSSlant: Shape {
    /// Horizontal lean as a fraction of the height (about 15°).
    var lean: CGFloat = 0.27

    func path(in rect: CGRect) -> Path {
        let dx = rect.height * lean
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + dx, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - dx, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The mark behind a date: filled gold when selected, a gold outline on today.
/// Shared by the week strip and the month grid.
struct LSDayMark: View {
    let isSelected: Bool
    let isToday: Bool
    let height: CGFloat

    /// Wider than tall, so a two-digit date clears the leaning sides.
    var width: CGFloat { height + 8 }

    var body: some View {
        if isSelected {
            LSSlant().fill(Color.lsSlash)
                .frame(width: width, height: height)
        } else if isToday {
            LSSlant()
                .stroke(Color.lsSlash, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                .frame(width: width - 2, height: height - 2)
        }
    }
}

/// Light rim above, shade below — makes a filled Circle read as a sphere
/// rather than a flat disc. Used by the period color dots and the color
/// picker swatches, which had identical copies of this gradient.
struct LSSphereRim: ViewModifier {
    func body(content: Content) -> some View {
        content.overlay {
            Circle().strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.35),
                        Color.black.opacity(0.20)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
        }
    }
}

extension View {
    /// Drop shadow in the content's own hue — see LSTintShadow.
    func lsTintShadow(_ tint: Color, opacity: Double = LS.tintShadowOpacity) -> some View {
        modifier(LSTintShadow(tint: tint, opacity: opacity))
    }
    /// The chromatic under-glow on a block that never overlaps another, like
    /// an all-day chip. Day-grid blocks use LSBlockGlow instead.
    func lsBlockGlow(_ tint: Color) -> some View {
        modifier(LSBlockGlowShadow(tint: tint))
    }
    /// The neutral card behind a day-grid block — see LSBlockSurface.
    func lsBlockSurface(cornerRadius: CGFloat = 5) -> some View {
        modifier(LSBlockSurface(cornerRadius: cornerRadius))
    }
    /// Pressed-in rim for circular chips — see LSRecessedCircle.
    func lsRecessedCircle(strength: Double = 1.0) -> some View {
        modifier(LSRecessedCircle(strength: strength))
    }
    /// Raised rim for filled circles — see LSSphereRim.
    func lsSphereRim() -> some View {
        modifier(LSSphereRim())
    }
    /// Conditionally apply a modifier — avoids ternary type mismatch.
    @ViewBuilder
    func ifTrue<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition { transform(self) } else { self }
    }
}
