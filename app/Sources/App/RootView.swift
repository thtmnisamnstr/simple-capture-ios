import CoreSpotlight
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
                RecordScreen(app: app) { router.finished(with: $0) }
                    .launchStyle(app.launch)
            case .addYourself(let dir, let camera):
                AddYourselfScreen(app: app, projectDir: dir, camera: camera) { router.finished(with: $0) }
                    .launchStyle(app.launch)
            }
        }
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                CaptureForMacBanner(link: app.link)
                ReceivedBanner(app: app)
                ArrivalBanner(router: router)
                TransferBanner(links: app.deviceLinks)
            }
        }
        .onOpenURL { url in Task { await app.openIncoming(url) } }
        .onContinueUserActivity(Handoff.activityType) { activity in
            if let info = Handoff.Info(userInfo: activity.userInfo) {
                Task { await app.continueHandoff(info) }
            }
        }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            if let name = ProjectIndex.folderName(from: activity) {
                let dir = app.paths.projects.appendingPathComponent(name).path
                if router.isWorking {
                    router.arrive(dir: dir, camera: nil, message: "The project you chose is ready to open.")
                } else {
                    router.openEditor(dir)
                }
            }
        }
        .onChange(of: QuickActions.shared.pending, initial: true) { _, _ in
            if app.client != nil { QuickActions.shared.route(router) }
        }
        .alert(
            app.openedMessage ?? "",
            isPresented: Binding(
                get: { app.openedMessage != nil }, set: { if !$0 { app.clearOpenedMessage() } })
        ) {
            Button("OK", role: .cancel) {}
        }
        .alert(
            "Pair with \u{201C}\(app.pendingPairing?.name ?? "")\u{201D}?",
            isPresented: Binding(
                get: { app.pendingPairing != nil }, set: { if !$0 { app.cancelPairing() } })
        ) {
            Button("Pair") { app.confirmPairing() }
            Button("Cancel", role: .cancel) { app.cancelPairing() }
        } message: {
            Text(
                "Pair only with your own devices. A paired device can copy projects and videos to and from this one."
            )
        }
        .onChange(of: app.link?.status) { _, status in app.noteLinkStatus(status) }
        .task { await app.startLaunch() }
    }

    @ViewBuilder private func sheetContent(_ sheet: AppRouter.Sheet) -> some View {
        switch sheet {
        case .importer:
            // The sheet sets its own detents (full height at accessibility text sizes).
            ImportSheet(app: app) { router.finished(with: $0) }
                .launchStyle(app.launch)
        case .export(let dir):
            // The sheet sets its own detents and sizing.
            ExportSheet(app: app, projectDir: dir) { router.dismissSheet() }
                .launchStyle(app.launch)
        case .settings:
            SettingsScreen(app: app)
                .presentationDetents([.large])
                .presentationSizing(.form)
                .launchStyle(app.launch)
        case .importFile(let path):
            ImportSheet(app: app, fileURL: URL(fileURLWithPath: path)) { router.finished(with: $0) }
                .launchStyle(app.launch)
        case .send(let item):
            SendToDeviceSheet(app: app, item: item)
                .presentationDetents([.large])
                .launchStyle(app.launch)
        case .recentlyDeleted:
            RecentlyDeletedScreen(backend: app.libraryBackend) {
                EngineEventHub.shared.deliver(.libraryChanged)
            }
            .presentationDetents([.large])
            .presentationSizing(.form)
            .launchStyle(app.launch)
        case .cloud(let dir):
            if let cloud = app.cloud {
                CloudScreen(cloud: cloud, projectDir: dir)
                    .presentationDetents([.large])
                    .presentationSizing(.form)
                    .launchStyle(app.launch)
            }
        case .exports:
            ExportsScreen(app: app)
                .presentationDetents([.large])
                .presentationSizing(.form)
                .launchStyle(app.launch)
        case .link:
            CopyToMacSheet(link: app.link, app: app)
                .presentationDetents([.large])
                .presentationSizing(.form)
                .launchStyle(app.launch)
        case .captureFake(let script):
            #if DEBUG
                if let link = app.link {
                    CaptureFakeSheet(link: link, script: CaptureFakeMac.Script(rawValue: script) ?? .flow)
                        .presentationDetents([.large])
                        .launchStyle(app.launch)
                }
            #else
                EmptyView()
            #endif
        case .lab:
            #if DEBUG
                LabScreen(app: app)
                    .presentationDetents([.large])
                    .launchStyle(app.launch)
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

extension View {
    /// Re-applies the debug launch arguments' appearance and text size inside sheets and covers,
    /// which do not inherit them from the root (`-scAppearance`, `-scTextSize xxxl`). Without the
    /// arguments the user's own settings apply.
    @ViewBuilder func launchStyle(_ launch: LaunchArguments) -> some View {
        if launch.largestText {
            self.preferredColorScheme(launch.appearance).dynamicTypeSize(.accessibility5)
        } else {
            self.preferredColorScheme(launch.appearance)
        }
    }
}
