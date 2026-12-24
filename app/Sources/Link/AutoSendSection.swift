import SwiftUI

/// Your Devices › New Recordings: the device each new recording goes to by itself (ADR-091).
struct AutoSendSection: View {
    let auto: AutoSend

    var body: some View {
        Section {
            Picker(
                "Send To",
                selection: Binding(get: { auto.target?.device_id }, set: { auto.choose($0) })
            ) {
                Text("Off").tag(String?.none)
                ForEach(auto.choices) { mac in
                    Text(mac.mac_name).tag(mac.device_id)
                }
            }
            .accessibilityIdentifier("auto-send")
            if let mac = auto.target, auto.waiting > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    Text(
                        auto.waiting == 1
                            ? "1 recording waits for \(mac.mac_name)."
                            : "\(auto.waiting) recordings wait for \(mac.mac_name).")
                    if let problem = auto.problem {
                        Text(problem)
                            .font(.footnote)
                            .foregroundStyle(Color(uiColor: .label).opacity(0.72))
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("auto-send-waiting")
                Button("Try Again") { auto.resume() }
                    .accessibilityIdentifier("auto-send-retry")
            }
        } header: {
            Text("New Recordings")
        } footer: {
            Text(
                "Each new recording on this \(UIDevice.current.model) is copied to the device you choose when it "
                    + "is nearby with simple-capture open, and stays here too. Open simple-capture to send "
                    + "recordings that are waiting.")
        }
    }
}
