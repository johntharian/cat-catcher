import SwiftUI

/// The one-time community rules shown before the first share. Agreeing is remembered in
/// `@AppStorage("acceptedCommunityRules")` by the share gate.
struct CommunityRulesView: View {
    let onAgree: () -> Void

    private let rules: [(icon: String, text: String)] = [
        ("cat.fill", "Only cats. Photos of anything else get removed."),
        ("hand.raised.fill", "Nothing offensive, cruel or rude, in photos or names."),
        ("eye.slash.fill", "No private information: no faces, house numbers, number plates, or anything that shows where someone lives."),
        ("xmark.shield.fill", "Rule-breakers' cats are removed, and they can be banned."),
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "person.3.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.orange)
                    .padding(.top, 12)
                Text("Community rules")
                    .font(.title.bold())
                Text("Cats you share can be seen by anyone using Cat Catcher. Please keep it friendly.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.secondaryText)

                VStack(alignment: .leading, spacing: 16) {
                    ForEach(rules, id: \.text) { rule in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: rule.icon)
                                .font(.title3)
                                .foregroundStyle(.orange)
                                .frame(width: 28)
                            Text(rule.text)
                                .foregroundStyle(Theme.primaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(18)
                .background(.background, in: RoundedRectangle(cornerRadius: 20))

                Button("I agree", action: onAgree)
                    .buttonStyle(CatchButtonStyle(prominent: true))
                    .padding(.top, 4)
            }
            .padding(24)
        }
    }
}
