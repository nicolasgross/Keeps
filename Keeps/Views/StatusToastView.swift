import SwiftUI

/// Brief, non-modal status message shown over the content and dismissed
/// automatically. Failed transfers are reported in the transfer sheet instead.
struct StatusToastView: View {
    let notice: StatusNotice

    private var iconColor: Color {
        switch notice.kind {
        case .success: .green
        case .cancellation: .secondary
        case .warning: .orange
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: notice.kind.systemImage)
                .foregroundStyle(iconColor)
                .accessibilityHidden(true)
            Text(notice.message)
                .font(.callout)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.quaternary, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
    }
}
