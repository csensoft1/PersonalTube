import SwiftUI
import LocalAuthentication

struct ParentPIN: View {
    let setup: Bool
    let success: () -> Void
    @AppStorage("parentPINEnabled") private var enabled = false
    @AppStorage("pinAttempts") private var attempts = 0
    @AppStorage("pinDelay") private var delay = 0.0
    @State private var recovering = false
    @State private var validating = false
    @State private var current = ""
    @State private var newPIN = ""
    @State private var confirmation = ""
    @State private var error = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if enabled && !recovering {
                SecureField("Current PIN", text: $current).keyboardType(.numberPad)
                Button("Forgot PIN?") { recover() }.disabled(validating)
                Text("Anyone who can authenticate as the device owner can reset this PIN.").font(.footnote)
            }
            if setup || recovering {
                SecureField("New PIN (6 digits)", text: $newPIN).keyboardType(.numberPad)
                SecureField("Confirm PIN", text: $confirmation).keyboardType(.numberPad)
                Text("This PIN protects all locked profiles on this device. Device authentication can reset it.").font(.footnote)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            Button(setup || recovering ? "Save PIN" : "Unlock") { submit() }
            Button("Cancel", role: .cancel) { dismiss() }
        }.navigationTitle("Parent PIN")
    }

    private func recover() {
        validating = true
        Task {
            defer { validating = false }
            do {
                let context = LAContext()
                if try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Reset the ChannelNest parent PIN")) {
                    current = ""
                    newPIN = ""
                    confirmation = ""
                    error = ""
                    recovering = true
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func submit() {
        let keychain = KeychainStore()
        guard recovering || Date.now.timeIntervalSince1970 >= delay else {
            error = String(localized: "Too many attempts. Wait one minute and try again.")
            return
        }
        if enabled && !recovering && keychain.read(key: "pin") != current {
            attempts += 1
            if attempts >= 5 {
                delay = Date.now.timeIntervalSince1970 + 60
                attempts = 0
            }
            current = ""
            error = String(localized: "Unable to verify PIN.")
            return
        }
        attempts = 0
        if setup || recovering {
            guard newPIN.wholeMatch(of: /[0-9]{6}/) != nil, newPIN == confirmation else {
                error = String(localized: "Enter the same six digits twice.")
                return
            }
            guard keychain.save(key: "pin", value: newPIN) else {
                error = String(localized: "Couldn’t save PIN to Keychain.")
                return
            }
            delay = 0
            enabled = true
        }
        success()
        dismiss()
    }
}
