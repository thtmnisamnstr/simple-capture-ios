import SwiftUI

/// The root of the app (docs/PLAN.md D.8): the Library in a `NavigationStack`, the editor pushed
/// on it, Record and Add Yourself as full-screen covers, Import, Export, Settings and (debug
/// builds) Lab as sheets. Shows the startup error instead when the engine did not start.
struct RootView: View {
    let app: AppModel

    var body: some View {
        if let error = app.startupError {
            StartupErrorView(message: error)
        } else {
            RootNavigation(app: app, router: app.router)
        }
    }
}

private struct RootNavigation: View {
    let app: AppModel
    @Bindable var router: AppRouter

    var body: some View {
        NavigationStack(path: $router.path) {
            LibraryScreen(app: app)
                .navigationDestination(for: AppRouter.Route.self) { route in
                    switch route {
                    case .editor(let dir):
                        EditorScreen(app: app, projectDir: dir)
                    }
                }
        }
        .sheet(item: $router.sheet) { sheet in
            sheetContent(sheet)
        }
        .fullScreenCover(item: $router.cover) { cover in
            switch cover {
            case .record:
                RecordScreen(app: app) { _ in router.dismissCover() }
            case .addYourself(let dir):
                AddYourselfScreen(app: app, projectDir: dir) { _ in router.dismissCover() }
            }
        }
        .task { await app.startLaunch() }
    }

    @ViewBuilder private func sheetContent(_ sheet: AppRouter.Sheet) -> some View {
        switch sheet {
        case .importer:
            ImportSheet(app: app) { _ in router.dismissSheet() }
                .presentationDetents([.medium, .large])
                .presentationSizing(.form)
        case .export(let dir):
            ExportSheet(app: app, projectDir: dir) { router.dismissSheet() }
                .presentationDetents([.medium, .large])
                .presentationSizing(.form)
        case .settings:
            SettingsScreen(app: app)
                .presentationDetents([.large])
                .presentationSizing(.form)
        case .lab:
            #if DEBUG
                LabScreen(app: app)
                    .presentationDetents([.large])
            #else
                EmptyView()
            #endif
        }
    }
}

/// Shown when `Engine.new` failed: nothing else can work without it.
struct StartupErrorView: View {
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label("simple-capture could not start", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
                .textSelection(.enabled)
        } actions: {
            Text("Quit the app and open it again. If this keeps happening, restart your device.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("startup.error")
    }
}
