import SwiftUI

/// The shared pieces of every page: one layout, one row, one way to say what to do.

/// The big words a page starts with.
struct FlightTitle: View {
    let title: String
    var words = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.largeTitle.weight(.semibold)).tracking(-0.9).lineSpacing(-2)
                .accessibilityAddTraits(.isHeader)
            if !words.isEmpty {
                Text(words).font(.body).foregroundStyle(FlightPalette.detail).lineSpacing(3)
            }
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What to do, in order. The names of things on screen are **bold**.
struct FlightSteps: View {
    let steps: [String]
    /// The one being done, when that is known. Those before it are done.
    var now: Int?

    static func plain(_ step: String) -> String { step.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: " ›", with: ",") }
    static func styled(_ step: String) -> AttributedString {
        var words = AttributedString()
        for (index, part) in step.components(separatedBy: "**").enumerated() {
            var piece = AttributedString(part)
            if index % 2 == 1 { piece.inlinePresentationIntent = .stronglyEmphasized }
            words += piece
        }
        return words
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                let done = now.map { index < $0 } ?? false
                HStack(alignment: .top, spacing: 14) {
                    StepMark(number: index + 1, done: done, current: now == index)
                        .background(alignment: .top) {
                            if index + 1 < steps.count {
                                Rectangle().fill(FlightPalette.line).frame(width: 1.5).padding(.top, 34).padding(.bottom, 4)
                                    .frame(maxHeight: .infinity)
                            }
                        }
                    Text(Self.styled(step)).font(.body).lineSpacing(3)
                        .foregroundStyle(now == nil || now == index ? FlightPalette.ink : FlightPalette.detail)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 3).padding(.bottom, index + 1 < steps.count ? 26 : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Step \(index + 1). \(Self.plain(step))")
            }
        }
        .multilineTextAlignment(.leading)
    }
}
private struct StepMark: View {
    let number: Int
    let done: Bool
    let current: Bool
    @ScaledMetric(relativeTo: .body) private var size = 28.0
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().fill(current ? FlightPalette.ink : FlightPalette.soft)
                if done { Image(systemName: "checkmark").font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(FlightPalette.good) }
                else {
                    Text("\(number)").font(.system(size: size * 0.5, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(current ? FlightPalette.ground : FlightPalette.ink)
                }
            }
            .frame(width: size, height: size)
            Spacer(minLength: 0)
        }
    }
}

/// A sheet with a title and a way out.
struct FlightPage<Content: View, Bottom: View>: View {
    let title: LocalizedStringKey
    var id = "flight.done"
    var large = false
    let close: () -> Void
    @ViewBuilder let content: Content
    @ViewBuilder let bottom: Bottom

    var body: some View {
        NavigationStack {
            PageScroll { content }
                .modifier(PageBottom(bar: bottom))
                .navigationTitle(title).navigationBarTitleDisplayMode(large ? .large : .inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done", systemImage: "xmark", action: close).accessibilityIdentifier(id)
                    }
                }
        }
        .foregroundStyle(FlightPalette.ink).tint(FlightPalette.ink)
        .multilineTextAlignment(.leading)
        .presentationDragIndicator(.visible)
    }
}
/// An empty inset still counts as a tall one, and the page then
/// scrolls away past its own end. So a page without buttons gets no inset.
private struct PageBottom<Bar: View>: ViewModifier {
    let bar: Bar
    func body(content: Content) -> some View {
        if Bar.self == EmptyView.self { content } else { content.safeAreaInset(edge: .bottom) { bar } }
    }
}
extension FlightPage where Bottom == EmptyView {
    init(title: LocalizedStringKey, id: String = "flight.done", large: Bool = false, close: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.init(title: title, id: id, large: large, close: close, content: content) { EmptyView() }
    }
}
private struct PageScroll<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) { content }
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
                .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 32)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background { FlightPalette.ground.ignoresSafeArea() }
    }
}
/// A second level inside the sheet.
struct ChoicePage<Content: View, Bottom: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content
    @ViewBuilder let bottom: Bottom
    var body: some View {
        PageScroll { content }.modifier(PageBottom(bar: bottom)).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}
extension ChoicePage where Bottom == EmptyView {
    init(title: LocalizedStringKey, @ViewBuilder content: () -> Content) { self.init(title: title, content: content) { EmptyView() } }
}

extension View {
    /// Text that scrolls under a button fades out instead of being cut.
    func fadesBelow() -> some View {
        overlay(alignment: .bottom) {
            LinearGradient(colors: [FlightPalette.ground.opacity(0), FlightPalette.ground], startPoint: .top, endPoint: .bottom)
                .frame(height: 22).allowsHitTesting(false)
        }
    }
    func flightCard(radius: CGFloat = 22) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(FlightPalette.surface, in: shape).clipShape(shape)
            .overlay { shape.strokeBorder(FlightPalette.line, lineWidth: 1).allowsHitTesting(false) }
    }
}

/// Related rows, with what they're for above and what to know below.
struct FlightSection<Content: View>: View {
    var title: LocalizedStringKey?
    var footer: LocalizedStringKey?
    /// Where the lines between rows begin: past the icon, or at the text.
    var inset: CGFloat = 54
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(FlightPalette.detail)
                    .padding(.horizontal, 18).accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            Rectangle().fill(FlightPalette.line).frame(height: 0.7).padding(.leading, inset)
                        }
                        row
                    }
                }
            }
            .flightCard()
            if let footer {
                Text(footer).font(.footnote).foregroundStyle(FlightPalette.detail).lineSpacing(2)
                    .padding(.horizontal, 18).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct FlightRow<Trailing: View>: View {
    let title: LocalizedStringKey
    var note: LocalizedStringKey?
    var icon: String?
    @ViewBuilder let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        // Large text needs the width, so the status moves under the title.
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        HStack(spacing: 12) {
            if let icon {
                // Apple has no symbol for an AI agent.
                (icon == "robot" ? Image("Robot") : Image(systemName: icon)).font(.system(size: 17, weight: .regular)).frame(width: 24).accessibilityHidden(true)
            }
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body)
                    if let note { Text(note).font(.footnote).foregroundStyle(FlightPalette.detail) }
                }
                .fixedSize(horizontal: false, vertical: true).frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)
                trailing.layoutPriority(1)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12).frame(minHeight: 54).contentShape(Rectangle())
    }
}
extension FlightRow where Trailing == EmptyView {
    init(title: LocalizedStringKey, note: LocalizedStringKey? = nil, icon: String? = nil) {
        self.init(title: title, note: note, icon: icon) { EmptyView() }
    }
}

/// Where a row leads, and what it is set to now.
struct RowArrow: View {
    var value: LocalizedStringKey?
    /// Out to Settings or the web instead of on inside the app.
    var leaves = false
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        HStack(spacing: 8) {
            if let value { Text(value).foregroundStyle(FlightPalette.detail).lineLimit(1) }
            // With large text it would sit on a line of its own.
            if !type.isAccessibilitySize {
                Image(systemName: leaves ? "arrow.up.right" : "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(FlightPalette.detail.opacity(0.55)).accessibilityHidden(true)
            }
        }
    }
}

struct RowButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(FlightPalette.ink.opacity(configuration.isPressed ? 0.06 : 0))
    }
}
