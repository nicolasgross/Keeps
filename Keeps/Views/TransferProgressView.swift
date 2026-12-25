import SwiftUI

/// Progress step of the transfer sheet, shared by imports and exports.
struct TransferProgressView: View {
    enum Progress {
        case indeterminate
        case determinate(completed: Int, total: Int)
    }

    let title: String
    var detail: String? = nil
    var progress: Progress = .indeterminate
    var cancelHelp: String = "Cancel"
    var onCancel: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            switch progress {
            case .indeterminate:
                ProgressView()
                    .controlSize(.regular)
            case .determinate(let completed, let total):
                ProgressView(value: Double(completed), total: Double(max(total, 1)))
                    .frame(width: 240)
            }

            Text(title)
                .font(.callout)

            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if let onCancel {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .help(cancelHelp)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .accessibilityElement(children: .contain)
    }
}
