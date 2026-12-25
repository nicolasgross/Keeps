import SwiftUI

/// Last step of the transfer sheet after a failed or partly failed import or
/// export, listing every problem file.
struct TransferReportSheet: View {
    let report: TransferReport
    /// Heading above the problem list, such as “Not Imported”.
    let problemsTitle: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(report.title)
                .font(.headline)
            Text(report.summary)
                .fixedSize(horizontal: false, vertical: true)

            if !report.problems.isEmpty {
                Text(problemsTitle)
                    .font(.subheadline.weight(.semibold))
                ScrollView {
                    Text(report.problems.map { "• \($0)" }.joined(separator: "\n"))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(maxHeight: 200)
                .background(.quinary, in: RoundedRectangle(cornerRadius: 6))
            }

            HStack {
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .onExitCommand {
            dismiss()
        }
    }
}
