import Foundation
import SwiftUI

enum ChatMarkdownRenderer {
    static func attributedString(from markdown: String) -> AttributedString {
        (try? AttributedString(markdown: markdown)) ?? AttributedString(markdown)
    }
}

struct MarkdownMessageView: View {
    let markdown: String

    var body: some View {
        Text(ChatMarkdownRenderer.attributedString(from: markdown))
            .font(Theme.FontToken.coachResponse)
            .foregroundStyle(NellPalette.textPrimary)
            .lineSpacing(4)
            .textSelection(.enabled)
            .multilineTextAlignment(.leading)
            .tint(Theme.evergreen)
    }
}
