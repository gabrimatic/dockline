import SwiftUI

struct PreviewsPane: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        SettingsForm {
            Section {
                DockScene(cardShare: settings.previewSize.height / PreviewSize.large.height)
                    .frame(height: 176)
                    .frame(maxWidth: .infinity)
                    .opacity(settings.dockPreviews ? 1 : 0.4)
                    .listRowInsets(EdgeInsets())
                    .accessibilityHidden(true)
                Toggle("Show windows when the pointer is on a Dock icon", isOn: $settings.dockPreviews)
            }
            Section {
                Picker(selection: $settings.previewSize) {
                    ForEach(PreviewSize.allCases) { Text($0.title).tag($0) }
                } label: {
                    RowLabel("Size")
                }
                .pickerStyle(.segmented)
                Picker(selection: $settings.hoverDelay) {
                    ForEach(HoverDelay.allCases) { Text($0.title).tag($0) }
                } label: {
                    RowLabel("Appear", settings.hoverDelay.detail)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Dockline keeps a sharp picture of each window while it is in front, so a window Stage Manager has parked still shows at full size.")
                    .footnote()
            }
            .disabled(!settings.dockPreviews)
        }
    }
}

struct SwitcherPane: View {
    @Bindable private var settings = AppSettings.shared

    private static let keys: [(String, String)] = [
        ("⌥ ⇥", "Next window, most recent first"),
        ("⌥ ⇧ ⇥", "Back"),
        ("← → ↑ ↓", "Move through the cards"),
        ("W", "Close the window"),
        ("M", "Minimize it"),
        ("H", "Hide its app"),
        ("Q", "Quit its app"),
        ("esc", "Stay where you are"),
    ]

    var body: some View {
        SettingsForm {
            Section {
                Toggle(isOn: $settings.switcher) {
                    RowLabel("Switch windows with Option-Tab", "Hold Option and press Tab. Letting go of Option switches.")
                }
            }
            Section {
                ForEach(Self.keys, id: \.0) { key, what in
                    LabeledContent {
                        KeyCaps(keys: key)
                    } label: {
                        Text(what)
                    }
                }
            } header: {
                Text("While it is open").groupTitle()
            }
            .opacity(settings.switcher ? 1 : 0.5)
        }
    }
}

/// Keys drawn as caps, for a list of shortcuts.
struct KeyCaps: View {
    let keys: String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.split(separator: " ").enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Look.text)
                    .padding(.horizontal, 7)
                    .frame(minWidth: 24, minHeight: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Look.fill))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Look.hairline, lineWidth: 1))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct GeneralPane: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        SettingsForm {
            Section {
                Toggle(isOn: $settings.paused) {
                    RowLabel("Pause Dockline", settings.focusPaused ? "A Focus filter is pausing Dockline right now." : "No previews, no switcher and no pictures until you turn it off.")
                }
            }
            Section {
                LoginItemRow()
                Toggle(isOn: $settings.showMenuBarIcon) {
                    RowLabel("Show menu bar icon", settings.showMenuBarIcon ? nil : "Open Dockline again from Spotlight or Finder to come back here.")
                }
            }
        }
    }
}
