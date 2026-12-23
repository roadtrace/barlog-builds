import SwiftUI
import UIKit

enum Haptics {
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func impact() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
}

/// The short message at the bottom ("Set saved", "Set deleted · Undo"), like the web app's notice.
struct NoticeOverlay: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let notice = app.notice {
            HStack(spacing: 12) {
                Text(notice.text).font(.subheadline).lineLimit(2)
                Spacer(minLength: 4)
                if notice.undo {
                    Button("Undo") { Task { await app.undo() } }.font(.subheadline.weight(.semibold))
                }
                Button { app.dismissNotice() } label: { Image(systemName: "xmark").font(.footnote.weight(.semibold)) }
                    .accessibilityLabel("Dismiss message")
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .contain)
        }
    }
}

/// "Delete" with a red bin, for list rows. A list gives label icons the app's green unless the icon has its own color.
struct DeleteLabel: View {
    let title: String

    var body: some View {
        Label { Text(title) } icon: { Image(systemName: "trash").foregroundStyle(.red) }
    }
}

/// The check on green save buttons: white as in the original, dimmed while the button is disabled.
struct ConfirmMark: View {
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Image(systemName: "checkmark").foregroundStyle(isEnabled ? Color.white : Color.ink(0.35))
    }
}

/// DismissibleTip: a hint card the user can close for good.
struct TipCard: View {
    @Environment(AppModel.self) private var app
    let id: String
    let title: String
    let text: String
    @State private var busy = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("🫰").font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                guard !busy else { return }
                busy = true
                Task {
                    do { try await app.run { data, clock in data.dismissTip(id, clock) } }
                    catch { app.show("Could not dismiss. Please retry.") }
                    busy = false
                }
            } label: { Image(systemName: "xmark").foregroundStyle(.secondary) }
            .buttonStyle(.plain)
            .disabled(busy)
            .accessibilityLabel("Dismiss \(title)")
        }
        .padding(14)
        .background(.fill.tertiary, in: .rect(cornerRadius: 22))
    }
}

/// Runs one write with a busy flag, so a second tap cannot submit twice. Errors are shown in `error`.
@MainActor
func submit(_ busy: Binding<Bool>, _ error: Binding<String?>, _ work: @escaping @MainActor () async throws -> Void) {
    guard !busy.wrappedValue else { return }
    busy.wrappedValue = true
    error.wrappedValue = nil
    Task {
        do { try await work() } catch let failure { error.wrappedValue = failure.localizedDescription }
        busy.wrappedValue = false
    }
}

struct ErrorText: View {
    let text: String?
    var body: some View {
        if let text { Text(text).font(.footnote).foregroundStyle(Theme.red).accessibilityAddTraits(.isStaticText) }
    }
}

enum Format {
    /// displayWeight(): converted to the preferred unit, at most 2 decimals.
    static func weight(_ set: SetRecord, _ unit: WeightUnit) -> String { Units.display(set.weightValue, from: set.weightUnit, to: unit) }

    /// elapsedLabel(): "m:ss".
    static func elapsed(_ ms: Int64) -> String {
        let s = Int64((Double(max(0, ms)) / 1000).rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "2m", "1m 30s", "Off".
    static func rest(_ seconds: Int) -> String {
        if seconds == 0 { return "Off" }
        return seconds % 60 == 0 ? "\(seconds / 60)m" : seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
    }
}

extension Color {
    init(hexString: String?) {
        guard let hexString, hexString.hasPrefix("#"), let value = UInt32(hexString.dropFirst(), radix: 16) else {
            self = Theme.green
            return
        }
        // Stored workout colors are the web app's sRGB palette; show the original's
        // measured P3 colors for those eight, and any custom color as sRGB.
        let palette: [UInt32: UInt32] = [0xFF453A: 0xEB524D, 0xFF9900: 0xF09748, 0xFFD600: 0xF8D748, 0x00D94C: 0x3DC872,
                                         0xFF2D55: 0xEB4B62, 0x0088FF: 0x3F8EF7, 0xAF52DE: 0xC943EA, 0x8E8E93: 0x8E8E92]
        if let measured = palette[value] { self.init(hex: measured) } else { self.init(web: value) }
    }

    /// "#rrggbb" in sRGB, for saving a color picked with ColorPicker.
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        let c = { (v: CGFloat) in Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", c(r), c(g), c(b))
    }
}
