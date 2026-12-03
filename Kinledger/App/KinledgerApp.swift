import SwiftUI

@main
struct KinledgerApp: App {
    @State private var model = KinledgerApp.makeModel()
    @State private var pro = ProStore(unlocked: DesignFlags.pro)
    @State private var reminders = ReportReminderCenter.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        if !ScreenshotData.isActive {
            Diagnostics.shared.start()
            ReportReminderCenter.shared.start()
            UsageAnalytics.shared.start()
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if model.profile == nil {
                    OnboardingView()
                } else {
                    RootView()
                }
            }
                .designPresenter()
                .environment(model)
                .environment(pro)
                .environment(reminders)
                .task { pro.start() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        model.cloud.syncSoon(delay: .zero)
                        // Entitlements first, so daily_state says Pro correctly on the first launch of the day.
                        Task {
                            await pro.refreshEntitlements()
                            UsageAnalytics.shared.appBecameActive(analyticsState)
                        }
                    }
                    // Entries logged today decide whether next 1st's reminder is worth sending.
                    if phase != .inactive, !ScreenshotData.isActive {
                        Task { await reminders.reschedule(entries: model.entries) }
                    }
                }
                .onChange(of: pro.isPro) { UsageAnalytics.shared.updateUser(analyticsState) }
                .onChange(of: model.cloud.isSignedIn) { _, on in
                    UsageAnalytics.shared.backupChanged(on: on)
                    UsageAnalytics.shared.updateUser(analyticsState)
                }
                .environment(\.careProfile, model.careProfile)
                .tint(Palette.time)
        }
    }

    /// Counts for the daily statistics snapshot. Never what the entries say.
    private var analyticsState: UsageAnalytics.State {
        UsageAnalytics.State(entries: model.entries, recipients: model.recipients.count, isPro: pro.isPro,
                             backup: model.cloud.isSignedIn, reminder: reminders.isOn,
                             country: model.profile?.country.rawValue ?? "none")
    }

    private static func makeModel() -> AppModel {
        #if DEBUG
        if DesignFlags.has("-design") { return .design() }
        #endif
        return ScreenshotData.isActive ? .screenshots() : .live()
    }
}
