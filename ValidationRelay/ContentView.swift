//
//  ContentView.swift
//  ValidationRelay
//
//  Created by James Gill on 3/24/24.
//

import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("autoConnect") private var wantRelayConnected = false
    @AppStorage("keepAwake") private var keepAwake = true
    
    @AppStorage("selectedRelay") private var selectedRelay = "Beeper"
    @AppStorage("customRelayURL") private var customRelayURL = ""
    
    @State private var macIdentity: MacIdentity? = nil
    /// Backed by the same UserDefaults key MacIdentityStore.isEnabled reads.
    @AppStorage("macIdentityEnabled") private var macIdentityEnabled = false
    @State private var pendingAction: PendingAction? = nil
    /// One sheet at a time, from a single .sheet modifier: iOS 14 mishandles
    /// several .sheet modifiers in the same screen.
    @State private var activeSheet: ActiveSheet? = nil
    /// Which URL field has the keyboard, so it can show a Done button.
    @State private var editingField: String? = nil
    @State private var copiedIdentity = false
    @AppStorage(HealthMonitor.urlKey) private var heartbeatURL = ""
    @ObservedObject private var health = HealthMonitor.shared
    @ObservedObject private var updates = UpdateChecker.shared
    
    @ObservedObject var relayConnectionManager: RelayConnectionManager

    func getCurrentRelayURL() -> URL? {
        if selectedRelay == "Custom" {
            guard let components = URLComponents(string: customRelayURL.trimmingCharacters(in: .whitespacesAndNewlines)),
                  components.scheme?.lowercased() == "wss",
                  components.host?.isEmpty == false,
                  components.user == nil,
                  components.password == nil,
                  components.percentEncodedQuery == nil,
                  components.fragment == nil else {
                return nil
            }
            return components.url
        } else if selectedRelay == "pypush" {
            return URL(string: "wss://registration-relay.jjtech.dev/api/v1/provider")!
        }
        
        // Default to Beeper relay
        return URL(string: "wss://registration-relay.beeper.com/api/v1/provider")!
    }

    func connectCurrentRelay() {
        guard let url = getCurrentRelayURL() else {
            relayConnectionManager.connectionStatusMessage = "Custom relay must be a secure wss:// URL without embedded credentials or a query."
            return
        }
        relayConnectionManager.connectIfNeeded(url)
    }
    
    var body: some View {
        NavigationView {
            List {
                if let release = updates.available {
                    Section {
                        VStack(spacing: 12) {
                            HStack(spacing: 12) {
                                Image(systemName: "arrow.down.app.fill")
                                    .font(.title)
                                    .foregroundColor(.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Update available: v\(release.version)")
                                        .fontWeight(.semibold)
                                    Text("You have v\(appVersion)")
                                        .font(.footnote)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                            }
                            HStack(spacing: 10) {
                                Button("Release Notes") {
                                    updates.openReleaseNotes()
                                }
                                .buttonStyle(PillButtonStyle(prominent: false))
                                Button("Update") {
                                    activeSheet = .update
                                }
                                .buttonStyle(PillButtonStyle(prominent: true))
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                Section {
                    Toggle("Relay", isOn: $wantRelayConnected)
                        .onChange(of: wantRelayConnected) { newValue in
                            // Connect or disconnect the relay
                            if newValue {
                                connectCurrentRelay()
                            } else {
                                relayConnectionManager.disconnect()
                            }
                        }
                    HStack {
                        Text("Registration Code")
                        Spacer()
                        Text(relayConnectionManager.registrationCode)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                } footer: {
                    Text(relayConnectionManager.connectionStatusMessage)
                }
                Section {
                    //Toggle("Run in Background", isOn: .constant(false))
                    //    .disabled(true)
                    Picker("Relay", selection: $selectedRelay) {
                        Text("Beeper").tag("Beeper")
                        //Text("pypush").tag("pypush")
                        Text("Custom").tag("Custom")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: selectedRelay) { newValue in
                        // Disconnect when the user is switching relay servers
                        wantRelayConnected = false
                    }
                    if (selectedRelay == "Custom") {
                        HStack {
                            TextField("Custom Relay Server URL", text: $customRelayURL,
                                      onEditingChanged: { editingField = $0 ? "relay" : nil },
                                      onCommit: hideKeyboard)
                                .textContentType(.URL)
                                .keyboardType(.URL)
                                .autocorrectionDisabled()
                                .autocapitalization(.none)
                            if editingField == "relay" {
                                Button("Done", action: hideKeyboard)
                                    .buttonStyle(BorderlessButtonStyle())
                            }
                        }
                    }
                } header: {
                    Text("Connection settings")
                } footer: {
                    Text("Beeper's relay server is recommended for most users")
                }
                
                if let identity = macIdentity {
                    Section {
                        Toggle("Report as Mac", isOn: $macIdentityEnabled)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Serial Number")
                            Text(identity.serialNumber)
                                .font(.system(.body, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("UUID")
                            Text(identity.uniqueDeviceID)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        Button(copiedIdentity ? "Copied" : "Copy Identity") {
                            UIPasteboard.general.string = identity.backupText
                            copiedIdentity = true
                        }
                        Button("Enter Identity...") {
                            activeSheet = .identityEntry
                        }
                        Button("Generate New Identity") {
                            pendingAction = .newIdentity
                        }
                        .foregroundColor(.red)
                    } header: {
                        Text("Identity settings")
                    } footer: {
                        Text("Report as Mac is used for new registrations. Existing registrations keep working with it off. Copy Identity backs up this serial and UUID; Enter Identity restores them.")
                    }
                }
                
                Section {
                    HStack {
                        TextField("Check URL (https://hc-ping.com/...)", text: $heartbeatURL,
                                  onEditingChanged: { editingField = $0 ? "alerts" : nil },
                                  onCommit: hideKeyboard)
                            .textContentType(.URL)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()
                            .autocapitalization(.none)
                        if editingField == "alerts" {
                            Button("Done", action: hideKeyboard)
                                .buttonStyle(BorderlessButtonStyle())
                        }
                    }
                    Button("Send Test") {
                        hideKeyboard()
                        health.sendTest()
                    }
                    .disabled(heartbeatURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if !health.status.isEmpty {
                        Text(health.status)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text("Alerts")
                        Button {
                            activeSheet = .alertsInfo
                        } label: {
                            Image(systemName: "info.circle")
                        }
                        .buttonStyle(BorderlessButtonStyle())
                        .accessibilityLabel("About alerts")
                    }
                } footer: {
                    Text("Requires a free healthchecks.io account.")
                }

                Section {
                    // Navigation to Log page
                    NavigationLink(destination: LogView(logItems: relayConnectionManager.logItems)) {
                        Text("Log")
                    }
                    Button("Dim Display") {
                        UIScreen.main.brightness = 0.0
                        UIScreen.main.wantsSoftwareDimming = true
                    }
                    Toggle("Keep Awake", isOn: $keepAwake)
                        .onChange(of: keepAwake) { newValue in
                            UIApplication.shared.isIdleTimerDisabled = newValue
                        }
                    Button("Reset Registration Code") {
                        pendingAction = .resetRegistration
                    }
                    .foregroundColor(.red)
                    .frame(maxWidth: .infinity)
                } footer: {
                    Text("You will need to re-enter the code on your other devices. Keep ValidationRelay open in the foreground and keep this iPhone awake.")
                }

                Section {
                    VStack(spacing: 6) {
                        Text("Relay+ v\(appVersion)-test")
                            .foregroundColor(.secondary)
                        Button("Check for Updates") {
                            updates.checkNow()
                        }
                        .buttonStyle(BorderlessButtonStyle())
                        if !updates.status.isEmpty {
                            Text(updates.status)
                                .foregroundColor(.secondary)
                        }
                    }
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.grouped)
            .navigationBarHidden(true)
            .navigationBarTitle("", displayMode: .inline)
            .onAppear {
                UIApplication.shared.isIdleTimerDisabled = keepAwake
                if wantRelayConnected {
                    connectCurrentRelay()
                }
            }
            .onChange(of: scenePhase) { newPhase in
                guard newPhase == .active,
                      wantRelayConnected,
                      let url = getCurrentRelayURL() else {
                    return
                }
                UIApplication.shared.isIdleTimerDisabled = keepAwake
                relayConnectionManager.refreshOnForeground(url)
            }
        }
        .onAppear {
            refreshIdentity()
        }
        .alert(item: $pendingAction) { action in
            confirmation(for: action)
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .identityEntry:
                IdentityEntryView(current: macIdentity) { identity in
                    MacIdentityStore.save(identity)
                    relayConnectionManager.logItems.log("Mac identity entered manually")
                    refreshIdentity()
                }
            case .alertsInfo:
                AlertsInfoView()
            case .update:
                if let release = updates.available {
                    UpdateSheet(release: release)
                }
            }
        }
        
    }
    
    // MARK: - Mac identity
    
    enum ActiveSheet: String, Identifiable {
        case identityEntry, alertsInfo, update
        var id: String { rawValue }
    }

    enum PendingAction: Identifiable {
        case newIdentity
        case resetRegistration

        var id: String {
            switch self {
            case .newIdentity: return "newIdentity"
            case .resetRegistration: return "resetRegistration"
            }
        }
    }
    
    /// Closes the keyboard, whichever field has it. Works on iOS 14.
    func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        editingField = nil
    }

    var hasRegistration: Bool {
        !relayConnectionManager.savedRegistrationCode.isEmpty
    }

    /// Marketing version from the app bundle (e.g. "1.0.2"), shown at the bottom of the screen.
    var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }
    
    func refreshIdentity() {
        macIdentity = MacIdentityStore.currentOrCreate()
        copiedIdentity = false
    }
    
    func generateNewIdentity() {
        let identity = MacIdentity.generate()
        MacIdentityStore.save(identity)
        relayConnectionManager.logItems.log("Generated new Mac identity")
        refreshIdentity()
    }
    
    func resetRegistration() {
        relayConnectionManager.savedRegistrationURL = ""
        relayConnectionManager.savedRegistrationCode = ""
        relayConnectionManager.savedRegistrationSecret = ""
        relayConnectionManager.registrationCode = "None"
        wantRelayConnected = false
        // Apple activates each serial number once, so a new registration
        // needs a new identity.
        generateNewIdentity()
    }
    
    func confirmation(for action: PendingAction) -> Alert {
        switch action {
        case .newIdentity:
            return Alert(
                title: Text("Generate a new identity?"),
                message: Text("Registrations made with the current identity will stop renewing and must register again. Copy the current identity first if you might need it."),
                primaryButton: .destructive(Text("Generate")) { generateNewIdentity() },
                secondaryButton: .cancel()
            )
        case .resetRegistration:
            return Alert(
                title: Text("Reset registration code?"),
                message: Text("You will get a new code and a new Mac identity, and will need to register your other devices again."),
                primaryButton: .destructive(Text("Reset")) { resetRegistration() },
                secondaryButton: .cancel()
            )
        }
    }

}

/// A full-width rounded button. Works on iOS 14, unlike the built-in
/// bordered styles, which need iOS 15.
struct PillButtonStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundColor(prominent ? .white : .accentColor)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(prominent ? Color.accentColor : Color.accentColor.opacity(0.12))
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Shown before updating: release notes first, then what TrollStore needs.
struct UpdateSheet: View {
    let release: UpdateChecker.Release
    @Environment(\.presentationMode) private var presentationMode

    var body: some View {
        NavigationView {
            List {
                Section {
                    (Text("Read the release notes before updating.").bold()
                     + Text(" Some updates need a setting changed or a new code entered."))
                    Button("Release Notes") {
                        UpdateChecker.shared.openReleaseNotes()
                    }
                }
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("In TrollStore, go to Settings and turn on ") + Text("URL Scheme Enabled").bold() + Text(". It's off by default.")
                        Text("The first time you turn it on, TrollStore rebuilds the icon cache. The screen goes blank for a moment and TrollStore moves to the last spot on your Home Screen.")
                        Text("If TrollStore opens and nothing happens, the setting is off.")
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Requires a TrollStore setting")
                }
                Section {
                    Text("Reopen Validation Relay+. The relay is offline until you do.")
                } header: {
                    Text("After updating")
                }
                Section {
                    VStack(spacing: 10) {
                        Button("Install with TrollStore") {
                            UpdateChecker.shared.installWithTrollStore()
                            presentationMode.wrappedValue.dismiss()
                        }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        Button("Download .tipa Instead") {
                            UpdateChecker.shared.download()
                            presentationMode.wrappedValue.dismiss()
                        }
                        .buttonStyle(PillButtonStyle(prominent: false))
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            .listStyle(.insetGrouped)
            .navigationBarTitle("Update to v\(release.version)", displayMode: .inline)
            .navigationBarItems(
                leading: Button("Cancel") { presentationMode.wrappedValue.dismiss() }
            )
        }
    }
}

/// Details behind the (i) button in the Alerts section.
struct AlertsInfoView: View {
    @Environment(\.presentationMode) private var presentationMode

    private let triggers = [
        "The relay stops checking in (disconnected, app closed, or phone off or offline)",
        "Validation data fails",
        "The relay issues a new registration code",
        "The connection keeps dropping"
    ]

    private let steps = [
        "Create a free account at healthchecks.io and add a check. Set both Period and Grace Time to 5 minutes. The defaults (1 day and 1 hour) are much too slow.",
        "Copy the check's ping URL and paste it here.",
        "Tap Send Test. This only confirms the app can reach your check, which then shows as up on healthchecks.io. It doesn't send an email."
    ]

    var body: some View {
        NavigationView {
            List {
                Section {
                    Text("Sends one email when this relay has a problem and another when it recovers.")
                }
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(triggers, id: \.self) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("•")
                                Text(item)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Alerts are sent when")
                }
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(index + 1).")
                                Text(step)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Setup")
                } footer: {
                    Text("Leave the URL blank to turn alerts off.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationBarTitle("Alerts", displayMode: .inline)
            .navigationBarItems(
                trailing: Button("Done") { presentationMode.wrappedValue.dismiss() }
            )
        }
    }
}

/// Lets the user restore a saved identity, or enter one used elsewhere.
struct IdentityEntryView: View {
    let current: MacIdentity?
    let onSave: (MacIdentity) -> Void
    
    @Environment(\.presentationMode) private var presentationMode
    @State private var serial = ""
    @State private var uuid = ""
    @State private var error: String? = nil
    
    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextField("Serial number (C02...)", text: $serial)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .autocapitalization(.allCharacters)
                    TextField("UUID", text: $uuid)
                        .font(.system(.footnote, design: .monospaced))
                        .autocorrectionDisabled()
                        .autocapitalization(.allCharacters)
                } header: {
                    Text("These fields start filled with your current identity — not your clipboard. Edit them, or paste in an identity you saved earlier, then tap Save to replace the current one.")
                        .textCase(nil)
                } footer: {
                    Text(error ?? "Used to restore an identity you backed up with Copy Identity — for example on a new phone or after reinstalling.")
                        .foregroundColor(error == nil ? .secondary : .red)
                }
            }
            .navigationBarTitle("Enter Identity", displayMode: .inline)
            .navigationBarItems(
                leading: Button("Cancel") { presentationMode.wrappedValue.dismiss() },
                trailing: Button("Save") {
                    let (identity, message) = MacIdentity.parse(serial: serial, uuid: uuid)
                    if let identity = identity {
                        onSave(identity)
                        presentationMode.wrappedValue.dismiss()
                    } else {
                        error = message
                    }
                }
            )
            .onAppear {
                serial = current?.serialNumber ?? ""
                uuid = current?.uniqueDeviceID ?? ""
            }
        }
    }
}

#Preview {
    ContentView(relayConnectionManager: RelayConnectionManager())
}
