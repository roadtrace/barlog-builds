import UIKit

/// When any text field or text view starts editing, the cursor goes to the end of its text
/// (dropset rows, reps/weight, notes, names). Later taps while editing still move the cursor freely.
@MainActor
enum CaretAtEnd {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        let center = NotificationCenter.default
        for name in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                // queue: .main delivers on the main thread, so the text input never leaves it.
                nonisolated(unsafe) let input = note.object as? any UITextInput
                MainActor.assumeIsolated { moveToEnd(input) }
            }
        }
        // The plates keyboard attaches to the weight field when it begins editing (PlatesInput).
        center.addObserver(forName: UITextField.textDidBeginEditingNotification, object: nil, queue: .main) { note in
            nonisolated(unsafe) let field = note.object as? UITextField
            MainActor.assumeIsolated { if let field { PlatesInput.shared.didBegin(field) } }
        }
    }

    /// UIKit places the cursor at the tap point after this notification, so the move waits for
    /// the next turn of the main loop; moving it at once would be undone.
    private static func moveToEnd(_ input: (any UITextInput)?) {
        guard let input else { return }
        Task { @MainActor in
            let end = input.endOfDocument
            input.selectedTextRange = input.textRange(from: end, to: end)
        }
    }
}
