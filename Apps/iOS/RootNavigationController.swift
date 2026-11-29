import UIKit
import BitKit

/// The window's navigation stack, and the app-wide hardware-keyboard
/// shortcuts (B7), with the Mac's keys and titles: ⌘N New Page, ⌘T Today,
/// ⇧⌘J Journal, ⇧⌘K Tasks, ⌘O Search Pages, ⌘, Settings; Esc closes a sheet.
/// They live at the end of the responder chain, so a screen's own keys (the
/// editor's ⌘B, ⌘K, Tab) come first; each has a discoverability title for
/// the hold-⌘ panel.
final class RootNavigationController: UINavigationController {
    private var library: LibraryViewController? { viewControllers.first as? LibraryViewController }

    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        var commands = [
            command("New Page", "n", .command, #selector(newPage)),
            command(Place.todayTitle, "t", .command, #selector(goToday)),
            command(Place.journal.title ?? "Journal", "j", [.command, .shift], #selector(goJournal)),
            command(Place.tasks.title ?? "Tasks", "k", [.command, .shift], #selector(goTasks)),
            command("Search Pages", "o", .command, #selector(searchPages)),
            command("Settings", ",", .command, #selector(openSettings)),
        ]
        // Esc closes the sheet on top (Done or Cancel, whichever it has).
        if presentedViewController != nil, !(presentedViewController is UIAlertController) {
            let esc = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(closeSheet))
            esc.discoverabilityTitle = "Close"
            commands.append(esc)
        }
        return commands
    }

    private func command(_ title: String, _ input: String, _ flags: UIKeyModifierFlags, _ action: Selector) -> UIKeyCommand {
        let c = UIKeyCommand(title: title, action: action, input: input, modifierFlags: flags)
        c.discoverabilityTitle = title
        return c
    }

    /// Back to the Library (closing any sheet), then the action.
    private func fromLibrary(popping: Bool = true, _ action: (LibraryViewController) -> Void) {
        guard let library else { return }
        if presentedViewController != nil { dismiss(animated: false) }
        if popping { popToRootViewController(animated: false) }
        action(library)
    }

    @objc private func newPage() { fromLibrary(popping: false) { $0.newPage(parent: nil) } }
    @objc private func goToday() { fromLibrary(popping: false) { $0.openToday() } }
    @objc private func goJournal() {
        if topViewController is JournalViewController { return }
        fromLibrary(popping: false) { $0.openJournal() }
    }
    @objc private func goTasks() {
        if topViewController is TasksViewController { return }
        fromLibrary(popping: false) { $0.openTasks() }
    }
    @objc private func searchPages() {
        fromLibrary { library in
            DispatchQueue.main.async { library.navigationItem.searchController?.isActive = true }
        }
    }
    @objc private func openSettings() { fromLibrary(popping: false) { $0.showSettings() } }

    @objc private func closeSheet() {
        // A sheet with unsaved input keeps it (isModalInPresentation), as a swipe would.
        guard let sheet = presentedViewController, !sheet.isModalInPresentation else { return }
        sheet.dismiss(animated: true)
    }
}
