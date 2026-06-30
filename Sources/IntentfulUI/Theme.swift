import SwiftUI
import AppKit

public extension View {
    /// Show the macOS pointing-hand cursor on hover, so a custom (non-native)
    /// surface reads as clickable. Uses the declarative `pointerStyle` on macOS 15+
    /// — which, unlike manual push/pop, never leaves a stuck cursor when the view
    /// swaps out mid-hover (our screens swap a lot) — and falls back on older OSes.
    @ViewBuilder func handCursor() -> some View {
        if #available(macOS 15.0, *) {
            pointerStyle(.link)
        } else {
            onHover { inside in
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
        }
    }

    /// The standard back-navigation affordance for every screen's top-left control
    /// (ADR-0014, keyboard-first): the **⌘←** hotkey + a tooltip that shows it. Apply
    /// to the screen's "← back" / "← change intent" button. Only one such screen is
    /// mounted at a time, so the shortcut never collides.
    func backShortcut(_ label: String) -> some View {
        keyboardShortcut(.leftArrow, modifiers: .command)
            .help("\(label)  ⌘←")
    }
}

/// The intentful look — **"paper + command field"** (ADR-0013).
///
/// This is the single source of truth for the visual language. It replaces the
/// retired "warm calm" world (forest-green gradient, glowing coral orb, glass)
/// with a flat, editorial system: paper ground, dark ink, one scarce accent, and
/// solid cards with hairline ink borders. Screens compose from these tokens + the
/// primitives below (`.screen()`, `.paperCard()`, `TogglePillStyle`, …) — they
/// should never reach for a raw hex, opacity, radius, or `.system(size:)` font.
///
/// The visual source of truth is `mockups/theme-a-*.html`. Accent = steel-blue
/// (chosen over terracotta to keep clear separation from the semantic `block` red,
/// and to dodge the AI indigo tell — ADR-0013, Open decision ①).
public enum Theme {
    // MARK: Palette — destination (light / paper)
    // Flat paper ground; no gradients, no colored glows (ADR-0013).
    /// Paper ground `#F2EFE6` — every destination screen sits on this.
    public static let paper = Color(red: 0.949, green: 0.937, blue: 0.902)
    /// Raised card surface `#FBF9F3` — solid, lifted off `paper` by a hairline.
    public static let card  = Color(red: 0.984, green: 0.976, blue: 0.953)
    /// Inset tile `#ECE7DA` — app-icon tile / site globe well.
    public static let tile  = Color(red: 0.925, green: 0.906, blue: 0.855)

    /// Primary ink `#211E1A` — near-black text on paper.
    public static let ink   = Color(red: 0.129, green: 0.118, blue: 0.102)
    /// Secondary ink `#524D44`.
    public static let ink2  = Color(red: 0.322, green: 0.302, blue: 0.267)
    /// Muted ink `#8A8479` — captions / secondary labels.
    public static let muted = Color(red: 0.541, green: 0.518, blue: 0.475)
    /// Faint ink `#B8B2A6` — placeholder / disabled / dotted leaders.
    public static let faint = Color(red: 0.722, green: 0.698, blue: 0.651)

    /// Hairline `rgba(33,30,26,.10)` — the workhorse 1px border on paper.
    public static let line  = ink.opacity(0.10)
    /// Stronger hairline `rgba(33,30,26,.16)` — card borders, field rest state.
    public static let line2 = ink.opacity(0.16)

    /// The single FLAT brand accent — steel-blue `#2F5D8A`. Every primary/affirmative
    /// surface (CTA, selected, ring tint, caret, orb core). No gradient, no glow.
    public static let accent = Color(red: 0.184, green: 0.365, blue: 0.541)
    /// Accent at 8% (`#2F5D8A14`) — hover/selected wash, focus halo.
    public static let accentSoft = accent.opacity(0.08)
    /// Brightened accent `#5B93CC` — the variant that reads on the black island
    /// (ambient/dark register).
    public static let accentBright = Color(red: 0.357, green: 0.576, blue: 0.800)
    /// Ink that sits on the accent (`#FBF9F3`, ~card) — button/chip label on accent.
    public static let onAccent = Color(red: 0.984, green: 0.976, blue: 0.953)
    /// Ink that sits on the brightened accent on black (`#07131F`) — the island's
    /// affirmative buttons use dark navy ink on the lighter blue, not white.
    public static let onAccentBright = Color(red: 0.027, green: 0.075, blue: 0.122)

    // Semantic colors — kept distinct from `accent` (the reason we chose steel-blue).
    /// "in your lane / allowed" `#3C6140`.
    public static let allow = Color(red: 0.235, green: 0.380, blue: 0.251)
    /// "won't open this session / blocked" `#A8492F`.
    public static let block = Color(red: 0.659, green: 0.286, blue: 0.184)

    // MARK: Ambient register — surfaces that live OVER the user's work
    // (capsule, block toast, friction cards). These must read like macOS/iOS
    // *system* surfaces (Dynamic Island, notification banners, alerts), NOT the
    // branded paper world: native materials, system label colors, default SF,
    // and exactly one restrained brand accent. See ADR-0007.

    /// The Dynamic-Island capsule surface: **pure black**, to merge seamlessly with
    /// the physical notch. Opaque (nothing for reduce-transparency to do). On this
    /// black ground the accent should be the brightened `accentBright`.
    public static let island = Color.black

    // MARK: Radius — squared, small radii. The command field is the one soft shape.
    public enum Radius {
        public static let chip: CGFloat = 8
        public static let tile: CGFloat = 9     // app-icon tile / site globe well
        public static let button: CGFloat = 11
        public static let banner: CGFloat = 14  // ambient: macOS notification banner
        public static let card: CGFloat = 12
        public static let field: CGFloat = 17   // the ONE soft shape — command field
        public static let cardLarge: CGFloat = 16
        public static let island: CGFloat = 21  // ambient: Dynamic-Island capsule
        public static let panel: CGFloat = 18
    }

    // MARK: Space — padding/spacing scale
    public enum Space {
        public static let xs: CGFloat = 6
        public static let sm: CGFloat = 10
        public static let md: CGFloat = 14
        public static let lg: CGFloat = 20
        public static let xl: CGFloat = 30
        public static let xxl: CGFloat = 40
    }

    // MARK: Dim — backdrop opacities (calibration knobs)
    public enum Dim {
        /// The friction backdrop — the screen recedes behind the pause.
        /// A deliberate dogfood-tuning knob; keep it named, not buried in a view.
        public static let scrim = 0.55
    }

    // MARK: Motion — the calm rhythm (tokens from theme-a-typing.html).
    // Entrances = a 9px rise + fade, no spring/overshoot; the accent animates only
    // on state change; the breath is the only perpetual motion. Consuming views are
    // responsible for honouring `accessibilityReduceMotion` (pass `nil`/no offset).
    public enum Motion {
        /// Durations: fast `160ms`, base `300ms`, slow `440ms`.
        public static let fast: Double = 0.16
        public static let base: Double = 0.30
        public static let slow: Double = 0.44
        /// The breathing period (`6.5s`) and reveal stagger (`90ms`).
        public static let breath: Double = 6.5
        public static let stagger: Double = 0.09
        /// The vertical offset for a rise-and-fade entrance (`9px`).
        public static let rise: CGFloat = 9

        /// `ease-calm cubic-bezier(.22,.61,.36,1)` — gentle ease-out for entrances.
        public static func calm(_ duration: Double = base) -> Animation {
            .timingCurve(0.22, 0.61, 0.36, 1, duration: duration)
        }
        /// `ease-soft cubic-bezier(.4,0,.2,1)` — symmetric, for state changes.
        public static func soft(_ duration: Double = base) -> Animation {
            .timingCurve(0.4, 0, 0.2, 1, duration: duration)
        }
        /// Entrance animation (rise + fade).
        public static let entrance = calm()
        /// State-change animation (field focus, selection, accent shifts).
        public static let state = soft()
        /// The one perpetual motion: the breathing aperture / orb core.
        public static let breathe = Animation.easeInOut(duration: breath).repeatForever(autoreverses: true)
    }

    // MARK: Type — a committed grotesque (SF for now) + a mono for figures.
    // Sentence case everywhere; never all-caps labels (ADR-0013).

    /// The UI typeface — the committed grotesque. SF (`.default`) for now; swap the
    /// `design` here when the licensed face (Hanken Grotesk / Söhne) ships.
    /// NB: the historical name `rounded` is kept so the ~127 call sites don't churn;
    /// it is no longer SF-Rounded.
    public static func rounded(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .default)
    }

    /// Forward-looking alias for the UI face — prefer this in new code.
    public static func ui2(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }

    /// Monospaced face (SF Mono) — **all figures and time** (countdown, durations,
    /// the mono `kbd`, dotted-leader amounts).
    public static func mono(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    /// Native UI font (default SF) for the ambient/system-citizen surfaces.
    public static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

// MARK: - Layout primitives

/// The standard full-screen scaffold: padded content, centered on the paper ground.
/// Every top-level screen ends in `.screen()` instead of repeating the recipe.
public struct ScreenBackground: ViewModifier {
    var padding: CGFloat
    public func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.paper)
    }
}

/// The solid surface (fill + hairline ink border) in any shape — replaces the
/// retired translucent `GlassSurface`. Written once here; every card/pill composes
/// it via `.paperCard()`/`.paperPill()`. Pass `fill: nil` for a borders-only ghost,
/// `border: nil` to drop the hairline.
public struct SolidSurface<S: Shape>: ViewModifier {
    let shape: S
    var fill: Color?
    var border: Color?
    public func body(content: Content) -> some View {
        content
            .background { if let fill { shape.fill(fill) } }
            .overlay { if let border { shape.stroke(border, lineWidth: 1) } }
    }
}

public extension View {
    /// Full-screen paper scaffold. Use on every top-level screen.
    func screen(padding: CGFloat = Theme.Space.xxl) -> some View {
        modifier(ScreenBackground(padding: padding))
    }

    /// Solid surface in an arbitrary shape (card fill + hairline ink border).
    func cardSurface<S: Shape>(_ shape: S,
                               fill: Color? = Theme.card,
                               border: Color? = Theme.line2) -> some View {
        modifier(SolidSurface(shape: shape, fill: fill, border: border))
    }

    /// Solid card (rounded rectangle) on paper.
    func paperCard(_ radius: CGFloat = Theme.Radius.card,
                   fill: Color? = Theme.card,
                   border: Color? = Theme.line2) -> some View {
        cardSurface(RoundedRectangle(cornerRadius: radius, style: .continuous), fill: fill, border: border)
    }

    /// Solid pill (capsule) on paper.
    func paperPill(fill: Color? = Theme.card,
                   border: Color? = Theme.line2) -> some View {
        cardSurface(Capsule(), fill: fill, border: border)
    }

    /// Ambient surface — the native macOS material card for notices that live
    /// over the user's work (block toast, friction/block cards). See ADR-0007.
    func ambientCard(radius: CGFloat = Theme.Radius.banner) -> some View {
        modifier(AmbientCard(radius: radius))
    }
}

// MARK: - Ambient primitives (the system-citizen register)

/// A macOS-native notice surface: real `.regularMaterial` vibrancy over a faint
/// solid base, a hairline separator stroke, and a soft drop shadow — the look of
/// a notification banner / alert. Two deliberate behaviours:
///   • the solid base under the material means it stays legible even where the
///     renderer can't composite vibrancy (e.g. `ImageRenderer` snapshots);
///   • it honours **reduce-transparency** by dropping the material for a solid.
public struct AmbientCard: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    let radius: CGFloat

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let base = scheme == .dark ? Color(white: 0.13) : Color(white: 0.97)
        return content
            .background {
                if reduceTransparency {
                    shape.fill(base)
                } else {
                    // Material in front frosts the opaque base at runtime (true
                    // vibrancy sheen); where vibrancy can't composite (ImageRenderer
                    // snapshots) the material reads clear and the base stays legible.
                    shape.fill(.regularMaterial).background(shape.fill(base))
                }
            }
            .overlay(shape.strokeBorder(Color.primary.opacity(0.10)))
            .clipShape(shape)
            .shadow(color: .black.opacity(0.22), radius: 22, y: 10)
    }
}

/// Neutral action chip for ambient surfaces — a `.primary`-tinted capsule that
/// adapts to light/dark (vs the branded accent `ChipStyle`).
public struct AmbientButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.ui(12, .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.primary.opacity(configuration.isPressed ? 0.16 : 0.08), in: Capsule())
            .handCursor()
    }
}

// MARK: - Components

/// The breathing aperture — a flat accent disc with a *static* thin ring (the brand
/// mark). Replaces the glowy orb: no radial highlight, no orange glow. Only the core
/// breathes (`scale 0.9↔1.0`); the ring holds still. Honours reduce-motion.
public struct Orb: View {
    public var size: CGFloat
    @State private var breathe = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public init(size: CGFloat = 132) { self.size = size }
    public var body: some View {
        Circle()
            .fill(Theme.accent)
            .frame(width: size, height: size)
            // Honour reduce-motion: hold a calm mid-scale instead of breathing.
            .scaleEffect(reduceMotion ? 0.95 : (breathe ? 1.0 : 0.9))
            .animation(reduceMotion ? nil : Theme.Motion.breathe, value: breathe)
            // Static thin ring, inset ~8px beyond the core (mockup: 1.5px @ 22%).
            .overlay(
                Circle()
                    .strokeBorder(Theme.accent.opacity(0.22), lineWidth: 1.5)
                    .frame(width: size + 16, height: size + 16)
            )
            .onAppear { breathe = true }
    }
}

/// The wordmark's breathing mark — a flat accent disc with **no ring** (the ringless
/// variant of `Orb`, for the Home top bar). A calm continuous breath (`scale 0.9 ↔ 1.0`)
/// driven by the clock, NOT an `onAppear` toggle — so there is **no entrance/grow-in**:
/// on appear it's already mid-breath, then it just keeps breathing. Honours reduce-motion
/// (holds a calm mid-scale, no animation).
public struct BrandMark: View {
    public var size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public init(size: CGFloat = 20) { self.size = size }
    private let period: Double = 6   // one calm breath every 6s
    public var body: some View {
        let disc = Circle().fill(Theme.accent).frame(width: size, height: size)
        if reduceMotion {
            disc.scaleEffect(0.95)
        } else {
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let phase = (sin(2 * .pi * t / period) + 1) / 2   // 0…1, continuous (no jump on appear)
                disc.scaleEffect(0.9 + 0.1 * phase)               // breathe 0.9 ↔ 1.0
            }
        }
    }
}

/// The app icon, drawn from the same brand mark as `Orb` — a flat steel-blue
/// aperture (solid core + thin static ring) on a paper ground. No gradient, no
/// glow (the anti-slop opposite of the retired coral-on-green orb). Rendered to
/// `Resources/AppIcon` at 1024 via the snapshot harness.
public struct AppIconArt: View {
    public var size: CGFloat
    public init(size: CGFloat = 1024) { self.size = size }
    public var body: some View {
        ZStack {
            Theme.paper
            // static thin ring — the aperture
            Circle()
                .strokeBorder(Theme.accent.opacity(0.30), lineWidth: size * 0.020)
                .frame(width: size * 0.60, height: size * 0.60)
            // flat core
            Circle()
                .fill(Theme.accent)
                .frame(width: size * 0.42, height: size * 0.42)
        }
        .frame(width: size, height: size)
        .clipped()
    }
}

/// Accent call-to-action — flat accent rectangle, light ink, no glow (ADR-0013).
public struct CTAButton: View {
    let title: String
    let action: () -> Void
    public init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    public var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.rounded(16, .bold))
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 22).padding(.vertical, 13)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
        }
        .buttonStyle(.plain).handCursor()
    }
}

/// Secondary pill (recent intents, secondary actions) — solid card + hairline.
public struct ChipStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.rounded(13, .semibold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 13).padding(.vertical, 8)
            .paperPill(fill: configuration.isPressed ? Theme.tile : Theme.card)
            .handCursor()
    }
}

/// A square, hairline-bordered icon button (the mockup `.iconbtn`) — the quiet
/// in-session actions (more time · step away · stop) sit next to the primary CTA.
/// Hover lifts the border + ink to the accent ink.
public struct IconActionButton: View {
    let systemName: String
    let help: String
    let action: () -> Void
    @State private var hovering = false
    public init(_ systemName: String, help: String, action: @escaping () -> Void) {
        self.systemName = systemName; self.help = help; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(hovering ? Theme.ink : Theme.ink2)
                .frame(width: 50, height: 50)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card)
                        .stroke(hovering ? Theme.accent : Theme.line2)
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
        }
        .buttonStyle(.plain).handCursor()
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Secondary rectangle button — transparent, hairline border, ink text (the
/// mockup `.ghost`; the quiet counterpart to the accent `CTAButton`).
public struct GhostButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.rounded(14, .semibold))
            .foregroundStyle(configuration.isPressed ? Theme.ink : Theme.ink2)
            .padding(.horizontal, 20).padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.line2))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.button))
            .handCursor()
    }
}

/// A toggle pill that lights up the accent when selected — used for both the
/// duration chips and the "in your lane" site chips. Selected = solid accent +
/// light ink; unselected = card + hairline + ink.
public struct TogglePillStyle: ButtonStyle {
    let selected: Bool
    var accent: AnyShapeStyle
    var ink: Color
    public init(selected: Bool,
                accent: AnyShapeStyle = AnyShapeStyle(Theme.accent),
                ink: Color = Theme.onAccent) {
        self.selected = selected; self.accent = accent; self.ink = ink
    }
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.rounded(13, .bold))
            .foregroundStyle(selected ? ink : Theme.ink)
            .padding(.horizontal, 13).padding(.vertical, 7)
            .background(
                selected ? accent
                         : AnyShapeStyle(configuration.isPressed ? Theme.tile : Theme.card),
                in: Capsule()
            )
            .overlay(Capsule().stroke(selected ? Color.clear : Theme.line2, lineWidth: 1))
            .handCursor()
    }
}

/// The escape, reframed as a guilt-free pass you're entitled to play.
public struct JailFreeCard: View {
    /// Where it's drawn: `onDark` = the branded destination world (paper, ink);
    /// `onAmbient` = a native light/material surface (system ink). ADR-0007/0013.
    public enum Palette { case onDark, onAmbient }
    let palette: Palette
    let action: () -> Void
    public init(palette: Palette = .onDark, action: @escaping () -> Void) {
        self.palette = palette; self.action = action
    }

    private var title: Color { palette == .onDark ? Theme.ink : .primary }
    private var fill: AnyShapeStyle {
        palette == .onDark ? AnyShapeStyle(Theme.accentSoft) : AnyShapeStyle(.primary.opacity(0.05))
    }
    private var border: Color {
        palette == .onDark ? Theme.accent.opacity(0.45) : .primary.opacity(0.28)
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text("🎟️").font(.system(size: 16))
                Text("get out of jail free").font(Theme.rounded(12.5, .bold)).foregroundStyle(title)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(fill, in: RoundedRectangle(cornerRadius: Theme.Radius.chip))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.chip)
                    .strokeBorder(border, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
        }
        .buttonStyle(.plain).handCursor()
    }
}

/// Time-progress ring (the time-blindness aid) — flat accent arc, hairline track,
/// the time set in mono inside (ADR-0013).
public struct ProgressRing: View {
    var fraction: Double
    var label: String
    var sublabel: String?
    var tint: AnyShapeStyle
    var track: Color
    var ink: Color
    /// Defaults to the flat accent + hairline track. Ambient surfaces pass the
    /// brightened accent + system-appropriate track/ink. `sublabel` renders a small
    /// caption under the figure (e.g. "left" for a countdown).
    public init(fraction: Double, label: String, sublabel: String? = nil,
                tint: AnyShapeStyle = AnyShapeStyle(Theme.accent),
                track: Color = Theme.line2,
                ink: Color = Theme.ink) {
        self.fraction = fraction; self.label = label; self.sublabel = sublabel
        self.tint = tint; self.track = track; self.ink = ink
    }
    public var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: 9)
            Circle()
                .trim(from: 0, to: max(0.01, min(1, fraction)))
                .stroke(tint, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 4) {
                Text(label).font(Theme.mono(19, .semibold)).foregroundStyle(ink)
                if let sublabel {
                    Text(sublabel)
                        .font(Theme.rounded(10, .semibold))
                        .foregroundStyle(Theme.muted)
                        .textCase(.lowercase)
                }
            }
        }
    }
}
