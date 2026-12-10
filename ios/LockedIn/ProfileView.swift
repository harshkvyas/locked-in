import SwiftUI

struct ProfileView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var family: FamilyPreferences
    @Environment(\.dismiss) var dismiss
    @State private var page = -1
    @State private var profile = Profile()
    private var questions: [Question] {
        Question.all.filter { !family.isTeen || !["identity", "diagnosis", "medication", "caffeine", "meals", "movement"].contains($0.id) }
    }
    var body: some View {
        NavigationStack {
            Page {
                if page == -1 {
                    Text("LOCKED IN").font(.caption.weight(.heavy)).tracking(3).foregroundStyle(Theme.green)
                    Text("Your data\nis yours.").font(.system(.largeTitle, design: .rounded, weight: .bold))
                    Text("A little structure.\nRoom to be yourself.").font(.title2.weight(.medium))
                    Card {
                        Text("Choose your layout").font(.headline)
                        Picker("Layout", selection: Binding(get: { family.layout }, set: family.setLayout)) {
                            ForEach(FamilyLayout.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        Text("Teen layout keeps planning simple and starts with manual task entry. This stays on your device; it does not check your age or create an account.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Card {
                        Label("No account. No subscription.", systemImage: "person.crop.circle.badge.checkmark").font(.headline)
                        Text("We do not collect or upload your setup answers, tasks, or session history. They stay in this app on this device.")
                        Text("No ads, tracking, or analytics. Local data is excluded from device backups. You can export or delete it anytime.").foregroundStyle(.secondary)
                    }
                    Card {
                        Label("Choose what to share with yourself", systemImage: "hand.raised").font(.headline)
                        Text(family.isTeen ? "You can start with no setup. Optional planning preferences cover goals, starting points, and support style." : "A short, optional setup helps you choose planning support. Skip any question. It does not diagnose you or tell you which medication to take.")
                    }
                    PrimaryButton(title: family.isTeen ? "Open my plan" : "Make it feel like me") {
                        if family.isTeen { if store.update({ $0.setupDismissed = true }) { dismiss() } }
                        else { page = 0 }
                    }
                    Button(family.isTeen ? "Choose planning preferences (optional)" : "Skip setup and start focusing") {
                        if family.isTeen { page = 0; return }
                        if store.update({ $0.setupDismissed = true }) { dismiss() }
                    }.frame(maxWidth: .infinity).padding(.vertical, 10)
                    NavigationLink("Read the privacy policy") { PrivacyView() }.font(.footnote).frame(maxWidth: .infinity)
                    NavigationLink("Usage guide & terms") { UsageGuideView() }.font(.footnote).frame(maxWidth: .infinity)
                } else {
                    let question = questions[min(page, questions.count - 1)]
                    Text("OPTIONAL SETUP · \(page + 1) OF \(questions.count)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ProgressView(value: Double(page + 1), total: Double(questions.count)).accessibilityLabel("Setup progress")
                    Text(question.title).font(.largeTitle.bold())
                    Text(question.detail).foregroundStyle(.secondary)
                    ForEach(question.choices) { choice in
                        let selected = profile.answers[question.id, default: []].contains(choice.id)
                        Button {
                            var values = profile.answers[question.id, default: []]
                            if selected { values.removeAll { $0 == choice.id } }
                            else if question.multiple { values.append(choice.id) }
                            else { values = [choice.id] }
                            profile.answers[question.id] = values
                        } label: {
                            HStack(alignment: .center, spacing: 14) {
                                Text(choice.title).frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.title3)
                            }.padding(18).foregroundStyle(selected ? Theme.green : Color.primary)
                                .background(selected ? Theme.green.opacity(0.1) : Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                                .overlay(RoundedRectangle(cornerRadius: 18).stroke(selected ? Theme.green : .clear, lineWidth: 2))
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    PrimaryButton(title: page >= questions.count - 1 ? "Save my setup" : "Continue") { advance() }
                    Button("Skip this question") { profile.answers.removeValue(forKey: question.id); advance() }.frame(maxWidth: .infinity).padding(.vertical, 10)
                    Text("Only on this device. Every answer is optional.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(page == -1 ? "Welcome" : "Your setup").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if page >= 0 { Button("Back") { page -= 1 } }
                    else if store.state.profile != nil || store.state.setupDismissed { Button("Close") { dismiss() } }
                }
            }
        }.onAppear { profile = store.state.profile ?? Profile() }
    }
    private func advance() {
        if page < questions.count - 1 { page += 1 }
        else if store.update({ $0.profile = profile; $0.setupDismissed = true }) { dismiss() }
    }
}
