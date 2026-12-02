import SwiftUI

/// The debug Lab (docs/PLAN.md D.3 "Lab", M0.8 to M0.12): self-tests the owner runs on a real
/// device at ★ gates. Release builds contain only this placeholder; every other Lab type is
/// compiled in debug builds only.
struct LabScreen: View {
    let app: AppModel

    var body: some View {
        #if DEBUG
            LabListView(app: app)
        #else
            ContentUnavailableView(
                "Lab", systemImage: "testtube.2",
                description: Text("The Lab is only in debug builds."))
        #endif
    }
}
