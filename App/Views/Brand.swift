import SwiftUI

extension Color {
    // Explicit pairs keep secondary text and initials readable on tinted rows.
    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor:UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red:CGFloat(rgb >> 16) / 255,green:CGFloat((rgb >> 8) & 255) / 255,
                           blue:CGFloat(rgb & 255) / 255,alpha:1)
        })
    }

    static let pine = pair(0x086B57,0x086B57)
    static let brand = pair(0x076451,0x67E1BD)
    static let mist = pair(0xF1FAF6,0x0F1E1C)
    static let detail = pair(0x505D5A,0xC0CDC9)
    static let warning = pair(0xAE2428,0xFFA698)
    static let favorite = pair(0x955700,0xFFD269)
    static let initials = [
        pair(0x075546,0x83E9CC), pair(0x403C86,0xC1BCFF), pair(0x783B18,0xFFC19E),
        pair(0x105760,0x81DFE9), pair(0x72316F,0xEEAFF1)
    ]
}

struct Wordmark: View {
    var body: some View {
        HStack(spacing:8) {
            Image("mark").resizable().frame(width:26,height:26).accessibilityHidden(true)
            Text(verbatim:"solidMailer").font(.headline).tracking(-0.7)
        }
    }
}

struct Avatar: View {
    var title: String
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let initials = title.split(separator:" ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        let tint = Color.initials[(title.utf8.first.map(Int.init) ?? 0) % Color.initials.count]
        if !type.isAccessibilitySize {
            Text(verbatim:initials).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(tint).frame(width:36,height:36)
                .background(tint.opacity(0.10),in:Circle()).accessibilityHidden(true)
        }
    }
}

struct Feedback: View {
    @Environment(\.locale) private var locale
    let issue: MailIssue
    var body: some View {
        Label(issue.message(in:locale),systemImage:"exclamationmark.circle").font(.callout).foregroundStyle(Color.warning)
            .accessibilityIdentifier("feedback")
    }
}

extension View {
    func addressInput() -> some View {
        keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
    }
}
