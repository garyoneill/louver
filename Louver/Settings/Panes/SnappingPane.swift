import SwiftUI
import AppKit

struct SnappingPane: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            PaneHeader(tab: .snapping, subtitle: "Snap windows by dragging them to a screen edge, or with the keyboard.")

            Section("Mouse") {
                Toggle(isOn: $settings.dragSnapEnabled) {
                    Text("Drag to Snap")
                    Text("Drag a window to a screen edge or corner to snap it there.")
                }
                Toggle(isOn: $settings.mouseMoveEnabled) {
                    Text("Move and Resize with \(settings.mouseTrigger.symbol)")
                    // (It snaps at the edges only while Drag to Snap, above, is on.)
                    Text(settings.dragSnapEnabled
                         ? "Drag anywhere on a window to move or snap it. Right-click and drag to resize it."
                         : "Drag anywhere on a window to move it. Right-click and drag to resize it.")
                }
            }

            Section {
                Toggle(isOn: $settings.keyboardSnappingEnabled) {
                    Text("Keyboard Snapping")
                    Text("Snap the front window with shortcuts. Change them in Shortcuts.")
                }
                Picker(selection: $settings.repeatBehavior) {
                    ForEach(RepeatBehavior.allCases) { Text($0.title).tag($0) }
                } label: {
                    Text("When Pressed Again")
                    Text(settings.repeatBehavior.detail)
                }
                .disabled(!settings.keyboardSnappingEnabled)
            } header: {
                Text("Keyboard")
            } footer: {
                // Under the shortcuts it's about, not under Snap Assist.
                Text("Larger and Smaller also resize the window snapped alongside.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section {
                Toggle(isOn: $settings.snapAssistEnabled) {
                    Text("Snap Assist")
                    Text("Snap a window, then pick another to fill the space beside it.")
                }
            }

            Section("Spacing") {
                LabeledContent {
                    HStack(spacing: 10) {
                        Slider(value: Binding(get: { settings.windowGap }, set: { settings.windowGap = $0.rounded() }), in: 0...24) {
                            Text("Gap Between Windows")
                        }
                        .labelsHidden()
                        .frame(width: 180)
                        .accessibilityValue(settings.windowGap == 0 ? "None" : "\(Int(settings.windowGap)) points")
                        Text(settings.windowGap == 0 ? "None" : "\(Int(settings.windowGap)) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                            .accessibilityHidden(true)
                    }
                } label: {
                    Text("Gap Between Windows")
                    Text("Space around each snapped window.")
                }
                LayoutPreview(gap: settings.windowGap)
                    .frame(height: 132)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .accessibilityHidden(true)
            }

        }
        .formStyle(.grouped)
    }
}

/// A miniature desktop showing the current gap setting.
private struct LayoutPreview: View {
    let gap: Double

    var body: some View {
        let screenW: CGFloat = 210, screenH: CGFloat = 132
        let g = CGFloat(gap) * 0.45                       // scaled to the miniature
        let menuBar: CGFloat = 7
        let areaH = screenH - menuBar
        let half = (screenW - g * 3) / 2
        let quarterH = (areaH - g * 3) / 2

        ZStack(alignment: .topLeading) {
            // Drawn in the label colour, like the other miniatures: the gaps are the subject.
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07))
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(width: screenW, height: menuBar)
            window(width: half, height: areaH - g * 2)
                .offset(x: g, y: menuBar + g)
            window(width: half, height: quarterH)
                .offset(x: g * 2 + half, y: menuBar + g)
            window(width: half, height: quarterH)
                .offset(x: g * 2 + half, y: menuBar + g * 2 + quarterH)
        }
        .frame(width: screenW, height: screenH)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
        .animation(.easeOut(duration: 0.15), value: gap)
    }

    private func window(width: CGFloat, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.primary.opacity(0.28)).frame(width: 3, height: 3) }
                Spacer()
            }
            .padding(.horizontal, 4)
            .frame(height: 8)
            Rectangle().fill(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: max(width, 0), height: max(height, 0))
        .background(Color(nsColor: .underPageBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
    }
}

/// macOS 15+ has built-in edge-drag tiling, which would show a second preview.
enum SystemTiling {
    static var isEnabled: Bool {
        guard #available(macOS 15.0, *) else { return false }
        let value = CFPreferencesCopyAppValue("EnableTilingByEdgeDrag" as CFString, "com.apple.WindowManager" as CFString)
        return (value as? Bool) ?? true   // on by default
    }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!)
    }
}
