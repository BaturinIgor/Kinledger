import SwiftUI

/// Monthly report preview and PDF (R6–R8). The private web link comes with cloud sync.
struct ReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(ProStore.self) private var pro
    @Environment(ReportReminderCenter.self) private var reminders
    @State private var showPaywall = false
    @State private var paywallSource = "report_pdf"
    @State private var month: Date = Calendar.current.startOfMonth(for: .now)
    @State private var includeNotes = false
    @State private var shared: SharedFile?
    @State private var sharedLink: SharedLink?
    @State private var isMakingLink = false

    private var report: MonthReport { MonthReport(entries: model.entries, month: month) }

    private var months: [Date] {
        let calendar = Calendar.current
        let current = calendar.startOfMonth(for: .now)
        return (0..<12).compactMap { calendar.date(byAdding: .month, value: -$0, to: current) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("Month", selection: $month) {
                        ForEach(months, id: \.self) { m in
                            Text(m.formatted(.dateTime.month(.wide).year())).tag(m)
                        }
                    }
                    .pickerStyle(.menu)
                    .onChange(of: month) { _, new in
                        let back = Calendar.current.dateComponents([.month], from: new, to: Calendar.current.startOfMonth(for: .now)).month ?? 0
                        UsageAnalytics.shared.reportMonthChanged(monthsBack: back)
                    }

                    ReportPage(report: report, includeNotes: includeNotes)

                    Toggle("Include my private notes", isOn: $includeNotes)
                        .padding(.horizontal, 4)

                    PrimaryButton(title: pro.isPro ? String(localized: "Share PDF") : String(localized: "Share PDF with Pro")) {
                        if pro.isPro { sharePDF() } else { paywallSource = "report_pdf"; showPaywall = true }
                    }
                        .disabled(report.entries.isEmpty)
                        .accessibilityIdentifier("sharePDF")

                    if model.cloud.isSignedIn {
                        Button {
                            if pro.isPro { Task { await shareLink() } } else { paywallSource = "report_link"; showPaywall = true }
                        } label: {
                            Label(isMakingLink ? String(localized: "Making the link…") : String(localized: "Share a private link"), systemImage: "link")
                                .frame(maxWidth: .infinity, minHeight: Metrics.minTouch)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isMakingLink || report.entries.isEmpty)
                        Text("Family open it in any browser, no app or account. Turn links off any time in Me.")
                            .font(.footnote)
                            .foregroundStyle(Palette.textSecondary)
                    } else {
                        Label("Turn on backup in Me to send a private link your family opens without the app.",
                              systemImage: "link")
                            .font(.subheadline)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
                .padding(16)
                .frame(maxWidth: Metrics.maxContentWidth)
                .frame(maxWidth: .infinity)
            }
            .background(Palette.background)
            .navigationTitle("Report")
            .onChange(of: reminders.openMonth, initial: true) { _, opened in
                guard let opened else { return }
                month = Calendar.current.startOfMonth(for: opened)
                reminders.openMonth = nil
            }
            .sheet(item: $shared, onDismiss: askForReminder) { file in
                ShareSheet(items: [file.url])
            }
            .sheet(isPresented: $showPaywall) { PaywallView(source: paywallSource) }
            .sheet(item: $sharedLink, onDismiss: askForReminder) { link in
                ShareSheet(items: [link.url])
            }
        }
    }

    /// Asked once, right after the first report goes out, when a monthly nudge makes sense.
    private func askForReminder() {
        Task { await reminders.askAfterFirstShare(entries: model.entries) }
    }

    private func shareLink() async {
        isMakingLink = true
        defer { isMakingLink = false }
        switch await model.cloud.shareReportLink(month: month, includeNotes: includeNotes) {
        case .success(let url):
            sharedLink = SharedLink(url: url)
            UsageAnalytics.shared.reportShared(via: "link", includeNotes: includeNotes, entries: report.entries.count)
        case .failure(let failure):
            UsageAnalytics.shared.reportLinkFailed()
            model.problem = failure.message
        }
    }

    private func sharePDF() {
        do {
            shared = SharedFile(url: try ReportPDF.render(report: report, includeNotes: includeNotes, profile: model.careProfile))
            UsageAnalytics.shared.reportShared(via: "pdf", includeNotes: includeNotes, entries: report.entries.count)
        } catch {
            model.problem = String(localized: "Could not make the PDF: \(error.localizedDescription)")
        }
    }
}

/// The report body. Used on screen and rendered into the PDF, so both always match.
struct ReportPage: View {
    let report: MonthReport
    let includeNotes: Bool
    /// The PDF ends with where the app comes from: the family reading it is who it is for.
    var showsCredit = false
    @Environment(\.careProfile) private var profile

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(profile.nickname)'s care in \(report.month.formatted(.dateTime.month(.wide).year()))")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Palette.text)
                Text(report.headline(parentName: profile.nickname, money: { profile.money($0) }))
                    .font(.body)
                    .foregroundStyle(Palette.textSecondary)
            }

            Card { MonthStats(totals: report.totals) }

            if !report.spending.isEmpty {
                Card {
                    Text("Where my money went").font(.headline).foregroundStyle(Palette.text)
                    ForEach(report.spending, id: \.self) { line in
                        HStack {
                            Text(line.category.label).foregroundStyle(Palette.text)
                            Spacer()
                            Text(profile.money(line.cents))
                                .fontWeight(.semibold)
                                .foregroundStyle(Palette.money)
                        }
                    }
                }
            }

            Card {
                Text("All \(report.entries.count) entries").font(.headline).foregroundStyle(Palette.text)
                ForEach(report.entries) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(entry.occurredAt.formatted(.dateTime.month(.abbreviated).day()))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(Palette.textSecondary)
                                .lineLimit(1)
                                .fixedSize()
                                .frame(minWidth: 56, alignment: .leading)
                            Text(entry.title).foregroundStyle(Palette.text)
                            Spacer()
                            Text(Format.duration(minutes: entry.minutes)).foregroundStyle(Palette.time)
                            if let expense = entry.expense, expense.payer == .me {
                                Text(profile.money(expense.amountCents)).foregroundStyle(Palette.money)
                            }
                        }
                        // Large text: date, title and amounts each get a line.
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.occurredAt.formatted(.dateTime.month(.abbreviated).day()))
                                .foregroundStyle(Palette.textSecondary)
                            Text(entry.title).foregroundStyle(Palette.text)
                            HStack(spacing: 12) {
                                Text(Format.duration(minutes: entry.minutes)).foregroundStyle(Palette.time)
                                if let expense = entry.expense, expense.payer == .me {
                                    Text(profile.money(expense.amountCents)).foregroundStyle(Palette.money)
                                }
                            }
                        }
                        }
                        .font(.subheadline)
                        if includeNotes, let note = entry.note, !note.isEmpty {
                            Text(note)
                                .font(.footnote)
                                .foregroundStyle(Palette.textSecondary)
                                .padding(.leading, 56)
                        }
                    }
                }
                Text("\(report.receiptCount) receipts kept. Every entry shows when it was logged.")
                    .font(.footnote)
                    .foregroundStyle(Palette.textSecondary)
            }

            if showsCredit {
                Text("Made with Kinledger, a free care log for iPhone: \(Links.appStore.absoluteString)")
                    .font(.footnote)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

extension Calendar {
    func startOfMonth(for date: Date) -> Date {
        self.date(from: dateComponents([.year, .month], from: date)) ?? date
    }
}

#Preview {
    ReportView().environment(AppModel.preview()).environment(ProStore(unlocked: false))
        .environment(ReportReminderCenter.shared)
}

struct SharedLink: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}
