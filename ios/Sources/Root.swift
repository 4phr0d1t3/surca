import SwiftUI
import UIKit

enum Tab: Hashable, CaseIterable {
    /// The user's moment: planning, traveling or between trips.
    case now
    case trips, settings

    var title: LocalizedStringKey {
        switch self {
        case .now: "Now"
        case .trips: "Trips"
        case .settings: "Settings"
        }
    }

    var icon: String {
        switch self {
        case .now: "map"
        case .trips: "suitcase"
        case .settings: "gearshape"
        }
    }
}

/// Pages pushed inside a tab.
enum Page: Hashable {
    case trip(UInt32)
    case day(UInt32, Day)
    /// The trip again, day by day.
    case relive(UInt32, Day?)
    case appColor
    case data
}

/// What opens as a sheet.
enum Sheet: Identifiable, Hashable {
    case newTrip
    case editTrip(TripInfo)
    /// Looks for a place, for that day of a trip.
    case newStop(TripInfo, Day)
    /// One touched on the map.
    case newStopAt(TripInfo, Day, Coordinate)
    /// The one where the user is now: already visited.
    case here(TripInfo, Day, Coordinate)
    case editStop(TripInfo, StopInfo)
    /// The photos of the library that may be of that day.
    case suggestions(TripInfo, Day)
    /// The photos of a day, from that one on.
    case photos(TripInfo, Day, UInt32)
    /// The tip jar.
    case tips

    var id: Self { self }
}

/// Where the user is: the tab, the pages pushed, the open sheet.
@Observable
final class Nav {
    var tab: Tab = .now
    /// Bumped when a tab is left: it is built again, so it opens at the top.
    var builds: [Tab: Int] = [:]
    private var paths: [Tab: [Page]] = [:]
    /// The day on screen in a day's page: its arrows change it.
    var shownDay: Day?
    var sheet: Sheet?
    /// iPhone Duo: the system's bars stand on the right, and ours join them
    /// in that column.
    var rail = false
    /// Where its first button starts: under the system's indicators.
    var railTop: CGFloat = 0
    /// Split View on the Duo's left: no column from the system, so one of
    /// our own this wide is kept clear, mirrored on the left (0 otherwise).
    var reserved: CGFloat = 0
    var railOnLeft: Bool { reserved > 0 }

    /// What is on top in the current tab, over its first page.
    var page: Page? { paths[tab]?.last }
    var canGoBack: Bool { page != nil }

    func path(_ tab: Tab) -> Binding<[Page]> {
        // Read here, so the screen that asks is drawn again when it changes.
        let now = paths[tab] ?? []
        return Binding(
            get: { self.paths[tab] ?? now },
            set: { self.paths[tab] = $0 })
    }

    func open(_ page: Page) { paths[tab, default: []].append(page) }

    func back() {
        guard canGoBack else { return }
        paths[tab]?.removeLast()
    }

    func close(_ tab: Tab) { paths[tab] = [] }

    /// Closes every page: a trip was deleted, or all of them replaced.
    func closeTrips() {
        close(.now)
        close(.trips)
    }
}

struct RootView: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var nav = Nav()
    @State private var railWidth: CGFloat = 0
    /// The column's width the last time the system gave one: what Split
    /// View on the left keeps clear.
    @AppStorage("railWidth") private var learnedRailWidth: Double = 0
    private static let statusShift: CGFloat = 6.5
    /// How far left of the column's middle the system centers its status;
    /// none where there is no status to line up with.
    private var shift: CGFloat { nav.reserved > 0 ? 0 : Self.statusShift }

    var body: some View {
        Group {
            if nav.rail {
                // Every page stays built, and only the current one shows, as
                // in Apple's TabView: switching costs nothing (building a page
                // on release made the rail's animation stutter). A tab left
                // behind is built again, hidden, to open at the top.
                ZStack {
                    ForEach(Tab.allCases, id: \.self) { tab in
                        let shown = tab == nav.tab
                        TabPage(tab: tab)
                            .id(nav.builds[tab, default: 0])
                            .opacity(shown ? 1 : 0)
                            // At once: a fade showed both pages half
                            // transparent, which looked like the app dimming.
                            .animation(nil, value: nav.tab)
                            .allowsHitTesting(shown)
                            .accessibilityHidden(!shown)
                    }
                }
                .safeAreaPadding(.leading, nav.reserved)
                .overlay {
                    // Placed in screen coordinates, centered under the
                    // system's time and indicators, which sit a little left
                    // of the column's middle (measured on the device; iOS
                    // does not report it).
                    GeometryReader { screen in
                        Rail(top: nav.railTop)
                            .frame(width: railWidth, height: screen.size.height)
                            .position(
                                x: nav.railOnLeft ? railWidth / 2 : screen.size.width - railWidth / 2 - shift,
                                y: screen.size.height / 2)
                    }
                    .ignoresSafeArea()
                }
            } else {
                TabLayout()
            }
        }
        .environment(nav)
        .onChange(of: nav.tab) { left, _ in
            // Once the switch has drawn, so building it again, hidden,
            // does not stutter the rail; not if the user came back already.
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                if nav.tab != left {
                    nav.builds[left, default: 0] += 1
                    nav.close(left)
                }
            }
        }
        // Read here, where a change of color redraws the screen.
        .tint(store.accent)
        .background {
            GeometryReader { g in
                Color.clear
                    .onAppear { measure(g.safeAreaInsets, size: g.size) }
                    .onChange(of: g.safeAreaInsets) { _, new in measure(new, size: g.size) }
                    .onChange(of: g.size) { _, new in measure(g.safeAreaInsets, size: new) }
            }
        }
        // With a sheet open, its form says it.
        .modifier(ErrorAlert(active: nav.sheet == nil))
        .onChange(of: reduceMotion, initial: true) { _, on in Motion.reduced = on }
        .sheet(item: $nav.sheet) { sheet in
            SheetView(sheet: sheet)
                .safeAreaPadding(.leading, nav.reserved)
                .environment(nav)
                .tint(store.accent)
        }
    }

    /// Where the system's time and indicators end in the column, from the
    /// top of the screen: the lower of what iOS reports for its status bar
    /// and the bottom measured on the device (unfolded, the column has no
    /// Dynamic Island above them). Unfolded, iOS reports a bar that ends
    /// above the wifi, so its value alone is not enough.
    private static func statusBottom(screenWidth: CGFloat) -> CGFloat {
        // Unfolded screenshots are at about 2x, folded ones at 3x.
        let measured: CGFloat = screenWidth >= 600 ? 112 : 157
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        if let frame = scene?.statusBarManager?.statusBarFrame,
           frame.height > 0, frame.width > 0, frame.width < screenWidth / 3 {
            return max(frame.maxY, measured)
        }
        return measured
    }

    /// The rail goes where the safe area is wider on the right than on the
    /// left: the Dynamic Island standing on the right side.
    ///
    /// In Split View on the left of the Duo the system gives no column (its
    /// status is on the other app's side): the app keeps one as wide as the
    /// last it had, and the same layout as on the right.
    private func measure(_ insets: EdgeInsets, size: CGSize) {
        let window = size.width + insets.leading + insets.trailing
        let systemColumn = insets.trailing > insets.leading + 8
        let leftSplit = !systemColumn && learnedRailWidth > 0 && Self.windowEndsBeforeScreen()
        if systemColumn { learnedRailWidth = Double(insets.trailing) }
        railWidth = systemColumn ? insets.trailing : leftSplit ? CGFloat(learnedRailWidth) : 0
        nav.reserved = leftSplit ? railWidth : 0
        nav.rail = systemColumn || leftSplit
        // As on the right: the whole screen's width tells folded from not.
        nav.railTop = Self.statusBottom(screenWidth: Self.screenWidth ?? window) + 14
    }

    private static var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
    }

    private static var screenWidth: CGFloat? { scene?.screen.bounds.width }

    /// The app's window stops short of the screen's right edge: Split View,
    /// with the app on the left.
    private static func windowEndsBeforeScreen() -> Bool {
        guard let scene, let window = scene.windows.first else { return false }
        let frame = window.convert(window.bounds, to: scene.screen.coordinateSpace)
        return frame.maxX < scene.screen.bounds.width - 1
    }
}

/// Apple's tab bar, at the bottom.
struct TabLayout: View {
    @Environment(Nav.self) private var nav

    var body: some View {
        @Bindable var nav = nav
        TabView(selection: $nav.tab) {
            ForEach(Tab.allCases, id: \.self) { tab in
                TabPage(tab: tab)
                    .id(nav.builds[tab, default: 0])
                    .tabItem { Label(tab.title, systemImage: tab.icon) }
                    .tag(tab)
            }
        }
    }
}

struct TabPage: View {
    let tab: Tab

    var body: some View {
        switch tab {
        case .now: NowView()
        case .trips: TripsView()
        case .settings: SettingsView()
        }
    }
}

/// The right column on iPhone Duo: what applies to the page, right under
/// the system's indicators, and the tabs at the bottom. Sizes match the
/// system's own buttons in that column.
struct Rail: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    /// Where the first button starts, from the top of the screen.
    let top: CGFloat

    var body: some View {
        VStack(spacing: 12) {
            if nav.tab == .settings && nav.page == nil {
                RoundButton(systemImage: "heart.fill", label: "Support Surca", tint: Look.pink) { nav.sheet = .tips }
            }
            if nav.canGoBack {
                RoundButton(systemImage: "chevron.left", label: "Back") { nav.back() }
            }
            page
            Spacer(minLength: 0)
            RailTabs()
        }
        // From the screen's edges.
        .padding(.top, top)
        .padding(.bottom, 38)
        .animation(Motion.calm(.default), value: nav.page)
        // The page's own buttons, as it changes.
        .animation(Motion.calm(.default), value: nav.tab)
    }

    /// What the page on screen adds or changes.
    @ViewBuilder
    private var page: some View {
        switch nav.page {
        case .trip(let index):
            if let trip = store.trip(index) {
                RoundButton(systemImage: "pencil", label: "Edit trip") { nav.sheet = .editTrip(trip) }
            }
        case .day(let index, let day):
            if let trip = store.trip(index) {
                RoundButton(systemImage: "plus", label: "Add a place") {
                    nav.sheet = .newStop(trip, nav.shownDay ?? day)
                }
            }
        case nil where nav.tab != .settings:
            RoundButton(systemImage: "plus", label: "New trip") { nav.sheet = .newTrip }
        default:
            EmptyView()
        }
    }
}

/// The tabs, as icons. A tap picks one. Holding the thumb on them lifts the
/// bar and a glass lens follows the finger, picking where it is let go;
/// held still for most of a second, each name shows under its icon.
///
/// The selection is a circle with the same margin on every side, so the
/// bar's round ends are concentric with it.
struct RailTabs: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var pressing = false
    @State private var hovered: Tab?
    @State private var showLabels = false
    @State private var hold: Task<Void, Never>?
    /// One tick per haptic: the touch, then each tab the finger moves to.
    @State private var ticks = 0

    /// The selection circle; the bar is this plus the margin on each side:
    /// as wide as the system's buttons in this column.
    private let item: CGFloat = 42
    private let margin: CGFloat = 3
    private let gap: CGFloat = 8
    private let tabs = Tab.allCases
    private let spring = Animation.spring(response: 0.35, dampingFraction: 0.75)

    private var itemHeight: CGFloat { showLabels ? 58 : item }
    private var pitch: CGFloat { itemHeight + gap }

    var body: some View {
        let current = hovered ?? nav.tab
        let y = CGFloat(tabs.firstIndex(of: current) ?? 0) * pitch
        ZStack(alignment: .top) {
            if !pressing {
                Capsule()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: item, height: itemHeight)
                    .offset(y: y)
                    .transition(.opacity)
            }
            VStack(spacing: gap) {
                ForEach(tabs, id: \.self) { tab in
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon)
                            .symbolVariant(tab == nav.tab ? .fill : .none)
                            .font(.title3)
                        if showLabels {
                            Text(tab.title)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .top)))
                        }
                    }
                    .foregroundStyle(tab == current ? store.accent : Color.primary)
                    .frame(width: item, height: itemHeight)
                }
            }
            if pressing {
                // Past the selection by the same amount on every side.
                Lens()
                    .frame(width: item + 12, height: itemHeight + 12)
                    .offset(y: y - 6)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(margin)
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if !pressing {
                        ticks += 1
                        animate(spring) { pressing = true }
                        hold = Task {
                            try? await Task.sleep(for: .milliseconds(800))
                            if !Task.isCancelled && pressing {
                                animate(spring) { showLabels = true }
                            }
                        }
                    }
                    let under = tab(at: drag.location.y)
                    if under != hovered {
                        if hovered != nil { ticks += 1 }
                        animate(spring) { hovered = under }
                    }
                }
                .onEnded { drag in
                    hold?.cancel()
                    // Let go far to the left: changed their mind.
                    let picked = drag.location.x > -item ? tab(at: drag.location.y) : nav.tab
                    // The page switches at once; the rail springs back.
                    var now = Transaction()
                    now.disablesAnimations = true
                    withTransaction(now) { nav.tab = picked }
                    animate(spring) {
                        pressing = false
                        hovered = nil
                        showLabels = false
                    }
                })
        // Not interactive: the press is handled here, and the system's own
        // bounce fought with it on release.
        .glass(Capsule(), interactive: false)
        .scaleEffect(pressing ? 1.06 : 1)
        .sensoryFeedback(.selection, trigger: ticks)
        .accessibilityElement(children: .ignore)
        .accessibilityRepresentation {
            VStack {
                ForEach(tabs, id: \.self) { tab in
                    Button(tab.title) { nav.tab = tab }
                        .accessibilityAddTraits(tab == nav.tab ? .isSelected : [])
                }
            }
        }
    }

    private func tab(at y: CGFloat) -> Tab {
        let i = Int(((y - margin + gap / 2) / pitch).rounded(.down))
        return tabs[min(max(i, 0), tabs.count - 1)]
    }
}

/// The selection while the thumb is down: clear glass over the icons.
struct Lens: View {
    var body: some View {
        if #available(iOS 26, *) {
            Color.clear.glassEffect(.clear, in: Capsule())
        } else {
            Capsule().fill(.ultraThinMaterial)
        }
    }
}

/// A round glass button, as big as the system's own in the Duo's column.
struct RoundButton: View {
    static let size: CGFloat = 48

    let systemImage: String
    let label: LocalizedStringKey
    /// Filled with this color, its icon white or black: green saves, red removes.
    var tint: Color?
    /// The system's by default; bigger for what is done most.
    var size: CGFloat = RoundButton.size
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Glyph(name: systemImage, size: size)
                .foregroundStyle(tint?.ink ?? Color.primary)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(Circle(), tint: tint)
        .accessibilityLabel(Text(label))
    }
}

extension View {
    /// Liquid Glass on iOS 26, a blurred material before it.
    @ViewBuilder
    func glass<S: Shape>(_ shape: S, interactive: Bool = true, tint: Color? = nil) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else if let tint {
            background(tint, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}

/// A page pushed over a tab's first one.
struct PageView: View {
    @Environment(Nav.self) private var nav
    let page: Page

    var body: some View {
        Group {
            switch page {
            case .trip(let trip): TripPage(index: trip)
            case .day(let trip, let day): DayPageView(index: trip, first: day)
            case .relive(let trip, let day): ReliveView(index: trip, first: day)
            case .appColor: AccentPage()
            case .data: DataPage()
            }
        }
        // On the Duo it is in the column.
        .navigationBarBackButtonHidden(nav.rail)
    }
}

extension View {
    /// The pages any tab can push.
    func pages() -> some View {
        navigationDestination(for: Page.self) { PageView(page: $0) }
    }
}

struct SheetView: View {
    let sheet: Sheet

    var body: some View {
        NavigationStack {
            switch sheet {
            case .newTrip: TripForm(trip: nil)
            case .editTrip(let trip): TripForm(trip: trip)
            case .newStop(let trip, let day): PlaceSearchView(trip: trip, day: day)
            case .newStopAt(let trip, let day, let place):
                StopForm(trip: trip, day: day, stop: nil, draft: PlaceDraft(name: "", place: place))
            case .here(let trip, let day, let place):
                StopForm(trip: trip, day: day, stop: nil, draft: PlaceDraft(name: "", place: place), arriving: true)
            case .editStop(let trip, let stop):
                StopForm(trip: trip, day: stop.day, stop: stop, draft: PlaceDraft(name: stop.name, place: stop.place))
            case .suggestions(let trip, let day): SuggestionsView(trip: trip, day: day)
            case .photos(let trip, let day, let photo): PhotosView(trip: trip, day: day, first: photo)
            case .tips: TipsView()
            }
        }
    }
}

/// What could not be saved or deleted, said once for the whole app.
struct ErrorAlert: ViewModifier {
    @Environment(Store.self) private var store
    var active = true

    func body(content: Content) -> some View {
        content.alert(
            "Can't save",
            isPresented: Binding(
                get: { active && store.error != nil },
                set: { if !$0 && active { store.error = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.error ?? "")
        }
    }
}
