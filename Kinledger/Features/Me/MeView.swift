import SwiftUI

struct MeView: View {
    @Environment(AppModel.self) private var model
    @Environment(ProStore.self) private var pro
    @Environment(ReportReminderCenter.self) private var reminders
    @State private var showPaywall = false
    @State private var paywallSource = "me"
    @State private var shared: SharedFile?
    @State private var shareStatistics = UsageAnalytics.shared.isUserEnabled

    var body: some View {
        NavigationStack {
            List {
                CloudBackupSection()
                Section("Family on the report") {
                    ForEach(model.recipients) { person in
                        LabeledContent(person.name, value: person.relationLabel)
                    }
                    .onDelete { offsets in
                        for index in offsets { model.deleteRecipient(model.recipients[index].id) }
                    }
                    NavigationLink {
                        AddRecipientView()
                    } label: {
                        Label("Add a person", systemImage: "plus")
                    }
                }
                Section("Kinledger Pro") {
                    if pro.isPro {
                        Label("Pro is on. Thank you.", systemImage: "checkmark.seal")
                    } else {
                        Button { paywallSource = "me"; showPaywall = true } label: {
                            Label("Family report and tax export", systemImage: "sparkles")
                        }
                    }
                }
                Section {
                    if model.careProfile.country.hasTaxExport {
                        if pro.isPro {
                            NavigationLink {
                                TaxExportView()
                            } label: {
                                Label("Tax export", systemImage: "doc.text")
                            }
                        } else {
                            Button { paywallSource = "tax_export"; showPaywall = true } label: {
                                Label("Tax export · Pro", systemImage: "doc.text")
                            }
                        }
                    }
                    Button {
                        if let url = model.exportAllData() {
                            shared = SharedFile(url: url)
                            UsageAnalytics.shared.dataExported()
                        }
                    } label: {
                        Label("Export all my data", systemImage: "square.and.arrow.up")
                    }
                } footer: {
                    Text("A spreadsheet of every entry plus all receipt photos. Free, any time.")
                }
                Section {
                    NavigationLink {
                        TrashView()
                    } label: {
                        LabeledContent {
                            Text("\(model.trash.count)")
                        } label: {
                            Label("Trash", systemImage: "trash")
                        }
                    }
                    Toggle(isOn: reminderBinding) {
                        Label("Remind me on the 1st to send the report", systemImage: "bell")
                    }
                    Label("Notes are private by default", systemImage: "lock")
                    Link(destination: Links.privacy) {
                        Label("Privacy Policy", systemImage: "hand.raised")
                    }
                    Link(destination: Links.support) {
                        Label("Help and contact", systemImage: "questionmark.circle")
                    }
                    Button {
                        if let url = Diagnostics.shared.makeReport(app: .current) {
                            shared = SharedFile(url: url)
                            UsageAnalytics.shared.diagnosticsSent()
                        }
                    } label: {
                        Label("Send diagnostics", systemImage: "stethoscope")
                    }
                } footer: {
                    Text("Crash reports stay on this iPhone until you send them. They contain no entries, amounts or names.")
                }
                // Only in the App Store install with the Firebase config: elsewhere there is nothing to turn off.
                if UsageAnalytics.shared.configured {
                    Section {
                        Toggle(isOn: $shareStatistics) {
                            Label("Share anonymous usage statistics", systemImage: "chart.bar")
                        }
                        .onChange(of: shareStatistics) { _, on in UsageAnalytics.shared.setEnabled(on) }
                    } footer: {
                        Text("Counts such as how many entries you log and which screens you open. Never what you write, amounts, receipts or names.")
                    }
                }
            }
            .navigationTitle("Me")
            .sheet(item: $shared) { file in ShareSheet(items: [file.url]) }
            .sheet(isPresented: $showPaywall) { PaywallView(source: paywallSource) }
        }
    }
}

extension MeView {
    /// On asks iOS for permission; if notifications are off for Kinledger, the switch stays off.
    private var reminderBinding: Binding<Bool> {
        Binding(
            get: { reminders.isOn },
            set: { on in
                if on {
                    Task {
                        await reminders.turnOn(entries: model.entries)
                        // iOS may refuse notifications: only a reminder that is really on counts.
                        if reminders.isOn { UsageAnalytics.shared.reminderChanged(on: true) }
                    }
                } else {
                    reminders.turnOff()
                    UsageAnalytics.shared.reminderChanged(on: false)
                }
            }
        )
    }
}

struct AddRecipientView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var person = Recipient(id: UUID(), name: "", contact: "", relation: "Sibling")

    var body: some View {
        ScrollView {
            RecipientEditor(person: $person) { dismiss() }
                .padding(16)
        }
        .background(Palette.background)
        .navigationTitle("Add a person")
        .toolbar {
            Button("Save") {
                model.saveRecipient(person)
                dismiss()
            }
            .disabled(person.name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }
}
