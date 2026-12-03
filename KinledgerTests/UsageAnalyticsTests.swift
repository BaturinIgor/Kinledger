import Foundation
import Testing
@testable import Kinledger

/// Statistics carry counts and flags only, never what the person wrote about their parent.
struct UsageAnalyticsTests {
    private func entry(minutes: Int = 30, cents: Int? = 4_250, receipt: String? = "r.jpg",
                       note: String? = "Mom felt dizzy after the new pills") -> Entry {
        Entry(id: UUID(), category: .doctor, title: "Dr. Patel, cardiology", occurredAt: .now, loggedAt: .now,
              minutes: minutes, visit: true,
              expense: cents.map { Expense(amountCents: $0, payer: .me, medical: true, receiptPath: receipt) },
              note: note)
    }

    @Test func entryEventSaysNothingAboutTheEntry() {
        let params = UsageAnalytics.entryParameters(entry(), isNew: true, total: 12)
        let sent = UsageAnalytics.firebaseParameters(params)
        let text = sent.values.map { "\($0)" }.joined(separator: " ")
        for secret in ["Patel", "cardiology", "dizzy", "pills", "doctor", "4250", "42.5", "r.jpg"] {
            #expect(!text.contains(secret), "\(secret) would leave the phone")
        }
        #expect(Set(sent.keys) == ["kind", "is_new", "has_receipt", "has_note", "entries_total"])
        #expect(sent["kind"] as? String == "time_money")
        #expect(sent["has_receipt"] as? Int == 1)
        #expect(sent["entries_total"] as? Int == 12)
    }

    @Test func kindTellsWhichHalvesAreFilled() {
        #expect(UsageAnalytics.kind(of: entry(cents: nil)) == "time")
        #expect(UsageAnalytics.kind(of: entry(minutes: 0)) == "money")
        #expect(UsageAnalytics.kind(of: entry(minutes: 0, cents: nil)) == "visit")
    }

    @Test func dailyStateCountsOnly() {
        let old = Entry(id: UUID(), category: .groceries, title: "Groceries", occurredAt: .now.addingTimeInterval(-60 * 86_400),
                        loggedAt: .now, minutes: 0, visit: false,
                        expense: Expense(amountCents: 900, payer: .parent, medical: false, receiptPath: nil), note: nil)
        let state = UsageAnalytics.State(entries: [entry(), entry(cents: nil), old], recipients: 2, isPro: true,
                                         backup: false, reminder: true, country: Country.uk.rawValue)
        let sent = UsageAnalytics.firebaseParameters(state.payload)
        #expect(sent["entries_total"] as? Int == 3)
        #expect(sent["entries_30d"] as? Int == 2)
        #expect(sent["time_entries"] as? Int == 2)
        #expect(sent["money_entries"] as? Int == 2)
        #expect(sent["receipts"] as? Int == 1)
        #expect(sent["recipients"] as? Int == 2)
        #expect(sent["is_pro"] as? Int == 1)
        #expect(sent["backup_on"] as? Int == 0)
        #expect(sent["country"] as? String == "UK")
    }

    @Test func namesFollowFirebaseRules() {
        #expect(UsageAnalytics.firebaseName("entrySaved") == "entry_saved")
        #expect(UsageAnalytics.firebaseName("report.shared") == "report_shared")
        #expect(UsageAnalytics.firebaseName("1-paywall shown") == "paywall_shown")
        #expect(UsageAnalytics.firebaseName(String(repeating: "a", count: 60)).count == 40)
    }

    @Test func parametersAreTrimmedAndTyped() {
        var payload: [String: Any] = [:]
        for i in 0..<30 { payload["p\(i)"] = i }
        #expect(UsageAnalytics.firebaseParameters(payload).count == 25)
        let dropped = UsageAnalytics.firebaseParameters(["date": Date(), "entry": entry()])
        #expect(dropped.isEmpty, "unknown types are dropped, not described")
        let small = UsageAnalytics.firebaseParameters(["flag": true, "long": String(repeating: "x", count: 300)])
        #expect(small["flag"] as? Int == 1)
        #expect((small["long"] as? String)?.count == 100)
    }

    @Test func collectingIsOnUntilTurnedOff() throws {
        let defaults = try #require(UserDefaults(suiteName: "analytics-\(UUID().uuidString)"))
        #expect(UsageAnalytics.isUserEnabled(defaults))
        defaults.set(true, forKey: UsageAnalytics.optOutKey)
        #expect(!UsageAnalytics.isUserEnabled(defaults))
    }

    @Test @MainActor func nothingIsSentWithoutFirebaseConfig() {
        // Tests run without GoogleService-Info.plist, like every local and Debug build.
        #expect(!UsageAnalytics.isAvailable)
        let analytics = UsageAnalytics(defaults: UserDefaults(suiteName: "analytics-\(UUID().uuidString)")!)
        analytics.start()
        #expect(!analytics.configured)
        #expect(!analytics.isActive)
    }

    @Test func debugAndSimulatorSendOnlyWhenAsked() {
        #expect(!UsageAnalytics.sendsFrom(isDebug: true, isSimulator: false, forced: false))
        #expect(!UsageAnalytics.sendsFrom(isDebug: false, isSimulator: true, forced: false))
        #expect(UsageAnalytics.sendsFrom(isDebug: true, isSimulator: true, forced: true))
        #expect(UsageAnalytics.sendsFrom(isDebug: false, isSimulator: false, forced: false))
    }

    @Test func onlyTheAppStoreInstallSends() {
        #expect(UsageAnalytics.storeAllows(isSandbox: false, forced: false))
        // TestFlight and Xcode installs
        #expect(!UsageAnalytics.storeAllows(isSandbox: true, forced: false))
        // StoreKit could not tell: stay quiet
        #expect(!UsageAnalytics.storeAllows(isSandbox: nil, forced: false))
        #expect(UsageAnalytics.storeAllows(isSandbox: true, forced: true))
    }

    @Test func buildTypeSeparatesTestersFromTheStore() {
        #expect(UsageAnalytics.BuildType.make(isDebug: true, isSimulator: false, isSandbox: false) == .debug)
        #expect(UsageAnalytics.BuildType.make(isDebug: false, isSimulator: false, isSandbox: true) == .testflight)
        #expect(UsageAnalytics.BuildType.make(isDebug: false, isSimulator: false, isSandbox: false) == .appstore)
    }

    @Test func weekKeyIsIsoWeek() {
        var parts = DateComponents()
        parts.year = 2026; parts.month = 11; parts.day = 28; parts.hour = 12
        let date = Calendar.current.date(from: parts)!
        #expect(UsageAnalytics.weekKey(date) == "2026-W48")
        #expect(UsageAnalytics.dayKey(date) == "2026-11-28")
    }
}
