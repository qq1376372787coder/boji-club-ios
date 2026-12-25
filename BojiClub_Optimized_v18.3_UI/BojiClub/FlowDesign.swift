import SwiftUI

enum FlowPalette {
    static let paper = ClubUI.page
    static let ink = BojiColor.textPrimary
    static let secondaryInk = BojiColor.textSecondary
    static let silver = BojiColor.textTertiary
}

struct FlowBackground: View {
    var body: some View {
        ClubBackground()
    }
}

struct FlowHeading: View {
    let eyebrow: String
    let title: String
    let subtitle: String
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = BojiFontRole.pageTitle.size
    @ScaledMetric(relativeTo: .caption) private var eyebrowSize: CGFloat = 11
    private var showEyebrow: Bool {
        !eyebrow.isEmpty && !eyebrow.unicodeScalars.contains { $0.isASCII && CharacterSet.letters.contains($0) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showEyebrow {
            Text(eyebrow).font(.system(size: eyebrowSize, weight: .semibold, design: .monospaced))
                .tracking(2.5).foregroundStyle(ClubBrand.accent)
            }
            Text(title).font(.system(size: titleSize, weight: BojiFontRole.pageTitle.weight)).tracking(-1)
                .foregroundStyle(FlowPalette.ink).fixedSize(horizontal: false, vertical: true)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                .lineSpacing(5).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FlowSurface<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 18) { content }
            .frame(maxWidth: .infinity, alignment: .leading).padding(ClubUI.cardInset)
            .clubGlassEffect(in: RoundedRectangle(cornerRadius: ClubUI.cardRadius, style: .continuous))
    }
}

struct FlowButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
        }
        .buttonStyle(ClubActionButtonStyle(kind: .primary))
    }
}

struct FlowError: View {
    let message: String
    var body: some View {
        Label(message, systemImage: "exclamationmark.circle")
            .font(.footnote).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
