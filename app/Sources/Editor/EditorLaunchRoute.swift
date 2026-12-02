#if DEBUG
    import SwiftUI

    /// `-scScreen editor` (docs/PLAN.md D.3): opens the editor without taps. With `-scDemo 1` it
    /// makes the synthetic demo project first (about 6 s in the simulator); otherwise it opens the
    /// newest project in the library. The app's launch-argument router shows this view.
    struct EditorLaunchRoute: View {
        let app: AppModel
        @State private var dir: String?
        @State private var failure: String?

        var body: some View {
            NavigationStack {
                Group {
                    if let dir {
                        EditorScreen(app: app, projectDir: dir)
                    } else if let failure {
                        ContentUnavailableView(
                            "No Project to Edit", systemImage: "film", description: Text(failure))
                    } else {
                        ProgressView("Making the demo project…")
                            .accessibilityIdentifier("editor-route-progress")
                    }
                }
            }
            .task { await load() }
        }

        private func load() async {
            guard dir == nil, let client = app.client else {
                failure = app.startupError ?? failure
                return
            }
            do {
                if app.launch.demo {
                    let item = try await client.appDecoded("debug_make_demo", as: ProjectSummary.self)
                    dir = item.dir
                } else if let item = try await client.appDecoded("library", as: Library.self).items.first {
                    dir = item.dir
                } else {
                    failure = "Record or import a video first."
                }
            } catch {
                failure = engineErrorText(error)
            }
        }
    }
#endif
