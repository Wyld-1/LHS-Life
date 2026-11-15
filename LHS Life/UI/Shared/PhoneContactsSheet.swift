//
//  PhoneContactsSheet.swift
//  LHS Life
//
//  iPhone-only — school iPads can't place calls, so this never appears there.
//  Presented from the phone button in the iPhone toolbar.
//
//  Two sections:
//    Office   — La Salle's main office number
//    Support  — Upper Room (Catholic crisis, 24/7), Teen Link (WA peer line),
//               and 988 (national crisis lifeline)
//
//  iOS presents its native "Call {number}?" confirmation sheet on tap —
//  we never display the raw digits ourselves. Built as a stock grouped List,
//  matching Settings.
//

import SwiftUI
import UIKit

struct PhoneContactsSheet: View {

    @Environment(\.dismiss) private var dismiss

    // MARK: - Data

    private struct Contact {
        let label: String
        let detail: String?
        let number: String
        let color: Color
    }

    private static let office: [Contact] = [
        .init(
            label: "La Salle Office",
            detail: nil,
            number: "5092252900",
            color: Color.lsBlue
        ),
    ]

    private static let support: [Contact] = [
        .init(
            label: "Upper Room Crisis Hotline",
            detail: "A faith-based hotline in the Catholic Tradition. God's Love Has A Toll Free Number.",
            number: "8888088724",
            color: Color.lsGold
        ),
        .init(
            label: "Teen Link",
            detail: "Connects teens with other teens who understand what they're going through. Teen volunteers are there to listen and help with anything.",
            number: "8668336546",
            color: Color.lsSuccess
        ),
        .init(
            label: "988 Suicide & Crisis Lifeline",
            detail: "Get help right now for yourself or a loved one. Call or text 988.",
            number: "988",
            color: Color.lsDestructive
        ),
    ]

    // MARK: - Body

    // A stock grouped list, like Settings: a native title bar and sections
    // instead of the hand-built header, cards and dividers it had before.
    var body: some View {
        NavigationStack {
            List {
                Section("Office") { rows(Self.office) }
                Section("Support") { rows(Self.support) }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(Color.lsBlue)
    }

    // MARK: - Rows

    private func rows(_ contacts: [Contact]) -> some View {
        ForEach(contacts, id: \.number) { contact in
            Button { makeCall(contact.number) } label: {
                HStack(alignment: contact.detail == nil ? .center : .firstTextBaseline, spacing: LS.md) {
                    Image("phone-icon")
                        .resizable()
                        .renderingMode(.template)
                        .scaledToFit()
                        .frame(width: 20, height: 20)
                        .foregroundStyle(contact.color)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(contact.label)
                            .font(.headline)
                            .foregroundStyle(contact.color)
                        if let detail = contact.detail {
                            Text(detail)
                                .font(.subheadline)
                                // The label color, not .secondary: inside a
                                // button that would be a faded tint.
                                .foregroundStyle(Color(uiColor: .secondaryLabel))
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .accessibilityHint("Calls \(contact.label)")
        }
    }

    private func makeCall(_ number: String) {
        let digits = number.filter { $0.isNumber }
        guard let url = URL(string: "tel://\(digits)"),
              UIApplication.shared.canOpenURL(url) else { return }
        HapticEngine.shared.tap()
        UIApplication.shared.open(url)
    }
}

#Preview {
    PhoneContactsSheet()
}
