import SwiftUI

/// Empty-state placeholder for lists and screens, with an optional call to action.
///
/// Built from plain stacks, not `ContentUnavailableView`: a ContentUnavailableView that appears in a
/// sheet after the sheet's first render (the media sheet going from "Reading the video page…" to an
/// error) closes an AttributeGraph cycle between the sheet's root layout, which reads the content's
/// toolbar preference, and the view's own size-fitting layout. The next accessibility request on
/// that sheet then never finishes and the main thread stays at 100 %.
struct EmptyStateView: View {
    var title: String
    var systemImage: String
    var message: String
    var actionTitle: String?
    var action: (() -> Void)?

    init(_ title: String, systemImage: String, message: String,
         actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        VStack(spacing: Spacing.s) {
            Image(systemName: systemImage)
                .font(.largeTitle)
                .imageScale(.large)
                .foregroundStyle(.secondary)
                .padding(.bottom, Spacing.xs)
                .accessibilityHidden(true)
            Text(title)
                .font(Typography.screenTitle)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(Typography.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .padding(.top, Spacing.s)
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Loading placeholder shown while initial data is fetched.
struct LoadingStateView: View {
    var message: String = "Loading…"

    var body: some View {
        VStack(spacing: Spacing.m) {
            ProgressView()
                .controlSize(.regular)
            Text(message)
                .font(Typography.secondary)
                .foregroundStyle(Palette.secondaryLabel)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message)
    }
}

/// Section title with an optional trailing accessory (buttons, counts).
struct SectionHeader<Accessory: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var accessory: () -> Accessory

    init(_ title: String, subtitle: String? = nil, @ViewBuilder accessory: @escaping () -> Accessory) {
        self.title = title
        self.subtitle = subtitle
        self.accessory = accessory
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .font(Typography.sectionTitle)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(Typography.caption)
                        .foregroundStyle(Palette.secondaryLabel)
                }
            }
            Spacer(minLength: Spacing.s)
            accessory()
        }
    }
}

extension SectionHeader where Accessory == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

/// Metric card used on the dashboard and statistics screens.
struct StatCard: View {
    var title: String
    var value: String
    var systemImage: String
    var tone: StatusTone = .info
    var footnote: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label(title, systemImage: systemImage)
                .font(Typography.caption.weight(.medium))
                .foregroundStyle(Palette.secondaryLabel)
                .labelStyle(TintedIconLabelStyle(tint: tone.color))
            Text(value)
                .font(Typography.metric)
                .foregroundStyle(Palette.label)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let footnote {
                Text(footnote)
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryLabel)
                    .lineLimit(2)
            }
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.controlBackground, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Palette.separator))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue([value, footnote].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Label style that tints only the icon.
struct TintedIconLabelStyle: LabelStyle {
    var tint: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Spacing.xs) {
            configuration.icon.foregroundStyle(tint)
            configuration.title
        }
    }
}
