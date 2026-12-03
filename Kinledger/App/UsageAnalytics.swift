import FirebaseAnalytics
import FirebaseCore
import Foundation
import StoreKit
import SwiftUI

/// Anonymous usage statistics through Google Analytics for Firebase, the same scheme as our other apps
/// (Hearthmend, Sortelier). Events and setup: tools/analytics/README.md.
///
/// What leaves the phone is only counts and flags: how many entries, whether an entry has time, money or
/// a receipt, which screen is open, which plan was bought. Never titles, notes, amounts, categories, names,
/// contacts or the person cared for. Categories stay out on purpose: "doctor" or "pharmacy" would say
/// something about someone's health.
///
/// FirebaseAnalyticsCore without AdSupport, so no IDFA; IDFV and ad signals are off in project.yml.
/// Only the App Store install sends: not TestFlight, not a build from Xcode (StoreKit's AppTransaction decides,
/// and if it can't tell, nothing is sent). Nothing either without GoogleService-Info.plist (only the CI build
/// adds it), in Debug, on the simulator and while taking screenshots. In a debug run, -AnalyticsDebug turns it on
/// (add -FIRDebugEnabled to watch events in Firebase DebugView).
@MainActor
@Observable
final class UsageAnalytics {
    static let shared = UsageAnalytics()

    /// The switch in Me: true means off, no value means the person has not chosen (then `enabledByDefault`).
    nonisolated static let optOutKey = "analyticsOptOut"
    /// Opt-out, as in our other apps. Firebase collects nothing by itself
    /// (FIREBASE_ANALYTICS_COLLECTION_ENABLED = false); only `start()` turns collection on.
    nonisolated static let enabledByDefault = true

    @ObservationIgnored private let defaults: UserDefaults
    /// Firebase is set up: an App Store install with the config. Me shows the switch only then.
    private(set) var configured = false
    @ObservationIgnored private var screenStack: [String] = []

    enum Key {
        static let installSent = "analytics.installSent"
        static let firstSeen = "analytics.firstSeen"
        static let stateDay = "analytics.stateDay"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: Availability

    private static var configPath: String? {
        Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist")
    }

    /// The build carries GoogleService-Info.plist, and this is not Debug, the simulator or a screenshot run.
    /// Whether it is the App Store install is checked in `start()`.
    static var isAvailable: Bool {
        guard !ScreenshotData.isActive, configPath != nil else { return false }
        return sendsFrom(isDebug: isDebugBuild, isSimulator: isSimulator,
                         forced: isForced)
    }

    nonisolated static func sendsFrom(isDebug: Bool, isSimulator: Bool, forced: Bool) -> Bool {
        forced || (!isDebug && !isSimulator)
    }

    static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    enum BuildType: String {
        case debug, testflight, appstore

        static func make(isDebug: Bool, isSimulator: Bool, isSandbox: Bool) -> BuildType {
            if isDebug || isSimulator { return .debug }
            return isSandbox ? .testflight : .appstore
        }
    }

    /// TestFlight or a build installed from Xcode is the sandbox. nil: StoreKit could not tell.
    private static func isSandbox() async -> Bool? {
        guard let result = try? await AppTransaction.shared else { return nil }
        switch result {
        case .verified(let t): return t.environment != .production
        case .unverified: return nil
        }
    }

    /// Only the App Store install sends; testers and unknown installs never do. -AnalyticsDebug overrides.
    nonisolated static func storeAllows(isSandbox: Bool?, forced: Bool) -> Bool {
        forced || isSandbox == false
    }

    private static var isForced: Bool {
        ProcessInfo.processInfo.arguments.contains("-AnalyticsDebug")
    }

    nonisolated static func isUserEnabled(_ defaults: UserDefaults) -> Bool {
        (defaults.object(forKey: optOutKey) as? Bool).map { !$0 } ?? enabledByDefault
    }

    /// The switch in Me, as the person left it.
    var isUserEnabled: Bool { Self.isUserEnabled(defaults) }

    /// Firebase is set up and the person has not turned statistics off.
    var isActive: Bool { configured && isUserEnabled }

    // MARK: Lifecycle

    /// Once at launch. Firebase is set up only after StoreKit confirms the App Store install.
    func start() {
        guard Self.isAvailable, !configured, !starting else { return }
        starting = true
        Task {
            let sandbox = await Self.isSandbox()
            guard Self.storeAllows(isSandbox: sandbox, forced: Self.isForced) else { return }
            configure(isSandbox: sandbox ?? true)
        }
    }

    @ObservationIgnored private var starting = false
    @ObservationIgnored private var isSandboxInstall = true

    private func configure(isSandbox: Bool) {
        guard !configured,
              let path = Self.configPath,
              // a broken plist would crash in configure(); this way there are just no statistics
              let options = FirebaseOptions(contentsOfFile: path) else { return }
        isSandboxInstall = isSandbox
        FirebaseApp.configure(options: options)
        configured = true
        if defaults.object(forKey: Key.firstSeen) == nil {
            defaults.set(Date(), forKey: Key.firstSeen)
        }
        let enabled = isUserEnabled
        Analytics.setAnalyticsCollectionEnabled(enabled)
        if enabled { setBuildProperties() }
    }

    private func setBuildProperties() {
        if let first = defaults.object(forKey: Key.firstSeen) as? Date {
            Analytics.setUserProperty(Self.weekKey(first), forName: "first_seen_week")
        }
        // appstore for everyone but -AnalyticsDebug runs, which stay apart in the reports
        let type = BuildType.make(isDebug: Self.isDebugBuild, isSimulator: Self.isSimulator,
                                  isSandbox: isSandboxInstall)
        Analytics.setUserProperty(type.rawValue, forName: "build_type")
    }

    /// The switch in Me.
    func setEnabled(_ enabled: Bool) {
        defaults.set(!enabled, forKey: Self.optOutKey)
        guard configured else { return }
        Analytics.setAnalyticsCollectionEnabled(enabled)
        if enabled {
            setBuildProperties()
        } else {
            Analytics.resetAnalyticsData()
        }
    }

    /// The app became active: the install (once) and a snapshot of the log (once a day).
    func appBecameActive(_ state: State) {
        guard isActive else { return }
        if !defaults.bool(forKey: Key.installSent) {
            defaults.set(true, forKey: Key.installSent)
            // people updating from 1.0 already have entries: not a new install
            log("app_installed", ["is_update": state.entries > 0])
        }
        updateUser(state)
        let today = Self.dayKey(Date())
        guard defaults.string(forKey: Key.stateDay) != today else { return }
        defaults.set(today, forKey: Key.stateDay)
        var payload = state.payload
        if let first = defaults.object(forKey: Key.firstSeen) as? Date {
            payload["days_since_first_seen"] = max(0, Calendar.current.dateComponents([.day], from: first, to: Date()).day ?? 0)
        }
        log("daily_state", payload)
    }

    /// Pro or backup changed: keep the user properties current for segments.
    func updateUser(_ state: State) {
        guard isActive else { return }
        Analytics.setUserProperty(state.isPro ? "1" : "0", forName: "is_pro")
        Analytics.setUserProperty(state.backup ? "1" : "0", forName: "backup_on")
    }

    /// What `daily_state` reports. Counts and flags only.
    struct State {
        var entries: Int
        var entriesLast30Days: Int
        var timeEntries: Int
        var moneyEntries: Int
        var receipts: Int
        var recipients: Int
        var isPro: Bool
        var backup: Bool
        var reminder: Bool
        var country: String

        init(entries: [Entry], recipients: Int, isPro: Bool, backup: Bool, reminder: Bool, country: String,
             now: Date = .now) {
            let monthAgo = Calendar.current.date(byAdding: .day, value: -30, to: now) ?? now
            self.entries = entries.count
            entriesLast30Days = entries.filter { $0.occurredAt >= monthAgo }.count
            timeEntries = entries.filter { $0.minutes > 0 }.count
            moneyEntries = entries.filter { $0.expense != nil }.count
            receipts = entries.filter { $0.expense?.receiptPath != nil }.count
            self.recipients = recipients
            self.isPro = isPro
            self.backup = backup
            self.reminder = reminder
            self.country = country
        }

        var payload: [String: Any] {
            [
                "entries_total": entries,
                "entries_30d": entriesLast30Days,
                "time_entries": timeEntries,
                "money_entries": moneyEntries,
                "receipts": receipts,
                "recipients": recipients,
                "is_pro": isPro,
                "backup_on": backup,
                "reminder_on": reminder,
                "country": country,
            ]
        }
    }

    // MARK: Onboarding

    func onboardingStep(_ step: Int) { log("onboarding_step", ["step": step]) }
    func onboardingComplete(recipients: Int) { log("onboarding_complete", ["recipients": recipients]) }
    func onboardingRestoreOpened() { log("onboarding_restore_opened") }

    // MARK: Logging care

    /// An entry was saved from the quick log. Only its shape, never its contents.
    func entrySaved(_ entry: Entry, isNew: Bool, total: Int) {
        log("entry_saved", Self.entryParameters(entry, isNew: isNew, total: total))
    }

    nonisolated static func entryParameters(_ entry: Entry, isNew: Bool, total: Int) -> [String: Any] {
        [
            "kind": kind(of: entry),
            "is_new": isNew,
            "has_receipt": entry.expense?.receiptPath != nil,
            "has_note": entry.note != nil,
            "entries_total": total,
        ]
    }

    /// time, money, time_money or visit: which halves of the log an entry fills.
    nonisolated static func kind(of entry: Entry) -> String {
        switch (entry.minutes > 0, entry.expense != nil) {
        case (true, true): "time_money"
        case (true, false): "time"
        case (false, true): "money"
        case (false, false): "visit"
        }
    }

    // MARK: Report and exports

    /// via: pdf or link.
    func reportShared(via: String, includeNotes: Bool, entries: Int) {
        log("report_shared", ["via": via, "include_notes": includeNotes, "entries": entries])
    }

    func reportLinkFailed() { log("report_link_failed") }
    func taxExported() { log("tax_export") }
    func dataExported() { log("data_export") }
    func diagnosticsSent() { log("diagnostics_sent") }
    func reminderChanged(on: Bool) { log(on ? "reminder_on" : "reminder_off") }

    /// An entry went to Trash. total: entries left.
    func entryTrashed(total: Int) { log("entry_trashed", ["entries_total": total]) }

    /// The report tab moved to another month. months_back: 0 is this month.
    func reportMonthChanged(monthsBack: Int) { log("report_month_changed", ["months_back": monthsBack]) }

    /// The person opened the app from the reminder on the 1st.
    func reminderOpened() { log("reminder_opened") }

    /// iOS was asked to show the rating prompt (it decides whether it really appears). at: entries logged.
    func reviewPrompted(entries: Int) { log("review_prompted", ["entries_total": entries]) }

    // MARK: Backup

    func backupChanged(on: Bool) { log(on ? "backup_on" : "backup_off") }
    func reportLinksRevoked() { log("report_links_off") }
    func cloudAccountDeleted() { log("cloud_account_deleted") }

    // MARK: Pro

    /// source: where the paywall came from (me, tax_export, report_pdf, report_link).
    /// trial: the App Store offered this person the free week.
    func paywallShown(source: String, trial: Bool) {
        log("paywall_shown", ["source": source, "trial_offered": trial])
    }

    /// The person picked a plan on the paywall (the yearly one is preselected).
    func planSelected(_ id: String) { log("paywall_plan_selected", ["purchase_product_id": id]) }

    /// The paywall closed. purchased: Pro was on by then; seconds: how long it stayed open.
    func paywallClosed(source: String, purchased: Bool, seconds: Int) {
        log("paywall_closed", ["source": source, "purchased": purchased, "seconds": seconds])
    }

    func purchaseStarted(_ id: String) { log("purchase_started", ["purchase_product_id": id]) }
    func purchaseCancelled(_ id: String) { log("purchase_cancelled", ["purchase_product_id": id]) }
    func purchasePending(_ id: String) { log("purchase_pending", ["purchase_product_id": id]) }
    func purchaseFailed(_ id: String) { log("purchase_failed", ["purchase_product_id": id]) }

    /// The standard GA4 purchase event, so revenue shows in the reports.
    /// A free week is not revenue yet: it goes out as trial_started, and the App Store reports the paid renewal.
    func purchase(_ product: Product, isTrial: Bool) {
        guard !isTrial else {
            log("trial_started", ["purchase_product_id": product.id])
            return
        }
        log(AnalyticsEventPurchase, [
            AnalyticsParameterValue: NSDecimalNumber(decimal: product.price).doubleValue,
            AnalyticsParameterCurrency: product.priceFormatStyle.currencyCode,
            AnalyticsParameterItemID: product.id,
            "purchase_product_id": product.id,
        ])
    }

    /// result: found, not_found or failed.
    func restore(result: String) { log("restore_purchases", ["result": result]) }

    // MARK: Screens

    func screenAppeared(_ screen: String) {
        screenStack.removeAll { $0 == screen }
        screenStack.append(screen)
        logScreen(screen)
    }

    func screenDisappeared(_ screen: String) {
        let wasTop = screenStack.last == screen
        screenStack.removeAll { $0 == screen }
        if wasTop, let top = screenStack.last { logScreen(top) }
    }

    private func logScreen(_ screen: String) {
        guard isActive else { return }
        Analytics.logEvent(AnalyticsEventScreenView, parameters: [
            AnalyticsParameterScreenName: screen,
            AnalyticsParameterScreenClass: screen,
        ])
    }

    // MARK: Sending

    func log(_ name: String, _ payload: [String: Any] = [:]) {
        #if DEBUG
        if !ScreenshotData.isActive { print("[analytics]", name, payload) }
        #endif
        guard isActive else { return }
        var payload = payload
        if let screen = screenStack.last { payload["screen"] = screen }
        Analytics.logEvent(Self.firebaseName(name), parameters: Self.firebaseParameters(payload))
    }

    /// "entrySaved" and "entry.saved" -> "entry_saved": Firebase allows letters, digits and _, up to 40 characters.
    nonisolated static func firebaseName(_ name: String) -> String {
        var result = ""
        var previous: Character = "_"
        for char in name {
            defer { previous = char }
            if char == "." || char == "-" || char == " " {
                if !result.hasSuffix("_") { result.append("_") }
            } else if char.isUppercase {
                if !result.isEmpty && !result.hasSuffix("_") && (previous.isLowercase || previous.isNumber) { result.append("_") }
                result.append(contentsOf: char.lowercased())
            } else if char.isLetter || char.isNumber || char == "_" {
                result.append(char)
            }
        }
        while let first = result.first, !first.isLetter { result.removeFirst() }
        return String(result.prefix(40))
    }

    /// Parameters for Firebase: at most 25, strings up to 100 characters, flags as 0/1.
    nonisolated static func firebaseParameters(_ payload: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, value) in payload.sorted(by: { $0.key < $1.key }).prefix(25) {
            let name = firebaseName(key)
            switch value {
            case let flag as Bool: result[name] = flag ? 1 : 0
            case let number as Int: result[name] = number
            case let number as Double: result[name] = number
            case let text as String: result[name] = String(text.prefix(100))
            // other types are dropped: their description could carry more than intended
            default: continue
            }
        }
        return result
    }

    nonisolated static func dayKey(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The week of the first launch, like 2026-W48: retention cohorts.
    nonisolated static func weekKey(_ date: Date) -> String {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return String(format: "%04d-W%02d", parts.yearForWeekOfYear ?? 0, parts.weekOfYear ?? 0)
    }
}

extension View {
    /// Marks a screen as shown (screen_view).
    func analyticsScreen(_ screen: String) -> some View {
        onAppear { UsageAnalytics.shared.screenAppeared(screen) }
            .onDisappear { UsageAnalytics.shared.screenDisappeared(screen) }
    }
}
