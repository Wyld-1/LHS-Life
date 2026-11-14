//
//  ContactsTip.swift
//  LHS Life
//
//  A one-time popover on the header's phone button. Students were afraid
//  that tapping it would start a call. It only opens the Contacts sheet,
//  and every number there asks iOS to confirm before dialing. The tip says
//  so once, and goes away for good once the button is used.
//

import SwiftUI
import TipKit

struct ContactsTip: Tip {
    var title: Text { Text("La Salle Office & Help Lines") }
    var message: Text? { Text("All numbers confirm before dialing.") }
    var image: Image? { Image(systemName: "phone.fill") }
}

/// TipKit's own layout pins the image to the top and draws it large; this
/// centers a smaller one on the text, in the app's rounded type.
struct CompactTipStyle: TipViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: LS.md) {
            configuration.tip.image?
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.lsBlue)
            VStack(alignment: .leading, spacing: 2) {
                configuration.tip.title
                    .font(.lsHeadline)
                    .foregroundStyle(Color.lsPrimary)
                configuration.tip.message?
                    .font(.lsBody)
                    .foregroundStyle(Color.lsSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                configuration.tip.invalidate(reason: .tipClosed)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.lsSecondary)
                    .frame(width: 30, height: 30)
                    .background(Color.lsSecondary.opacity(0.18), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(LS.md)
    }
}
