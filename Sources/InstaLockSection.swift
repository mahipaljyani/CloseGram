import SwiftUI
import FamilyControls

/// State for the Instagram app lock. Owned by the settings screen, so the app picker
/// is attached there and isn't dismissed when the list redraws a row.
@MainActor
final class LockModel: ObservableObject {
    @Published var isOn = LockStore.isOn
    @Published var selection = LockStore.selection {
        didSet {
            LockStore.selection = selection
            LockStore.sync()
        }
    }
    @Published var unlockedUntil = LockStore.unlockedUntil
    @Published var showPicker = false
    @Published var message: String?

    var hasApps: Bool { !selection.applicationTokens.isEmpty }

    func setOn(_ on: Bool) {
        message = nil
        guard on else {
            isOn = false
            LockStore.isOn = false
            LockStore.lockAgainNow() // stops any timed unlock, then clears the shield
            unlockedUntil = nil
            return
        }
        Task {
            do {
                try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
                isOn = true
                LockStore.isOn = true
                LockStore.sync()
                if !hasApps { showPicker = true }
            } catch {
                message = "CloseGram needs Screen Time permission to lock Instagram. Try again, and tap Continue when iPhone asks."
            }
        }
    }

    /// The first unlock of the day goes straight through. After that it asks first.
    /// This is a UIKit alert because it belongs to no row, so the list redrawing can't dismiss it.
    func askToUnlock(_ stats: StatsStore) {
        let count = stats.day(Date()).unlocks
        guard count > 0 else {
            unlock(stats)
            return
        }
        let question = UnlockWords.question(after: count)
        let alert = UIAlertController(title: question.title, message: question.message, preferredStyle: .alert)
        let keep = UIAlertAction(title: "Keep it locked", style: .cancel)
        alert.addAction(keep)
        alert.addAction(UIAlertAction(title: "Unlock anyway", style: .default) { _ in self.unlock(stats) })
        alert.preferredAction = keep
        Self.topController?.present(alert, animated: true)
    }

    private static var topController: UIViewController? {
        var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    private func unlock(_ stats: StatsStore) {
        do {
            try LockStore.unlockForAWhile()
            stats.recordUnlock() // before the line below, which redraws the count
            unlockedUntil = LockStore.unlockedUntil
        } catch {
            message = "Couldn't unlock: \(error.localizedDescription)"
        }
    }

    func lockAgain() {
        LockStore.lockAgainNow()
        unlockedUntil = nil
    }
}

/// What the app says about how often you unlocked Instagram. It gets firmer as the count climbs,
/// but only states facts and asks.
enum UnlockWords {
    static func times(_ count: Int) -> String {
        switch count {
        case 1: return "once"
        case 2: return "twice"
        default: return "\(count) times"
        }
    }

    static func question(after count: Int) -> (title: String, message: String) {
        let message: String
        switch count {
        case 1: message = "Do you need it again?"
        case 2: message = "What do you need it for this time?"
        case 3, 4: message = "Do you really want to do that again?"
        default:
            let minutes = count * LockStore.unlockMinutes
            let total = minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
            message = "That's up to \(total) of unlocked time. Can this one wait until tomorrow?"
        }
        return ("You've already unlocked Instagram \(times(count)) today", message)
    }
}

/// Settings for locking the real Instagram app with Screen Time.
struct InstaLockSection: View {
    @ObservedObject var lock: LockModel
    @EnvironmentObject private var stats: StatsStore

    var body: some View {
        Section {
            Toggle("Lock the Instagram app", isOn: Binding(get: { lock.isOn }, set: { lock.setOn($0) }))
            if lock.isOn {
                Button(lock.hasApps ? "Change locked apps (\(lock.selection.applicationTokens.count))" : "Choose the Instagram app") {
                    lock.showPicker = true
                }
                if let until = lock.unlockedUntil, until > Date() {
                    LabeledContent("Unlocked until", value: until.formatted(date: .omitted, time: .shortened))
                    Button("Lock again now") { lock.lockAgain() }
                } else if lock.hasApps {
                    Button("Unlock for \(LockStore.unlockMinutes) minutes") { lock.askToUnlock(stats) }
                }
                let count = stats.day(Date()).unlocks
                if count > 0 {
                    Text("Unlocked \(UnlockWords.times(count)) today")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if let message = lock.message {
                Text(message).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("Instagram app")
        } footer: {
            Text("Puts a Screen Time block on the real Instagram app so you use CloseGram instead. The block is on whenever you're outside CloseGram. In the list, open Social or search for Instagram. When you need the app, for example to post a reel, unlock it for \(LockStore.unlockMinutes) minutes and it locks again by itself.")
        }
    }
}
