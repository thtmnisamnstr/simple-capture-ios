import SwiftUI

/// Settings > About > Licenses: the bundled fonts, text to speech and every Rust crate in the app,
/// each opening its licence text (docs/PLAN.md M8.5).
struct LicensesScreen: View {
    @State private var catalog: LicenseCatalog?
    @State private var error: String?
    @State private var query = ""

    var body: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
            }
            if let catalog {
                Section {
                    Text(
                        "simple-capture uses these fonts and open-source libraries. Tap one to read its licence."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                section("Fonts", catalog.fonts, catalog)
                section("Text to Speech", catalog.voice, catalog)
                section("Libraries", catalog.crates, catalog)
            } else if error == nil {
                ProgressView("Loading licences")
            }
        }
        .navigationTitle("Licenses")
        .searchable(text: $query, prompt: "Search licences")
        .accessibilityIdentifier("settings-licenses")
        .task {
            guard catalog == nil else { return }
            do {
                catalog = try LicenseCatalog.load()
            } catch {
                self.error = "The licence list is missing from this build."
            }
        }
    }

    private func matches(_ c: LicenseCatalog.Component) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || c.name.localizedCaseInsensitiveContains(q)
            || c.license.localizedCaseInsensitiveContains(q)
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [LicenseCatalog.Component], _ catalog: LicenseCatalog)
        -> some View
    {
        let shown = items.filter(matches)
        if !shown.isEmpty {
            Section(title) {
                ForEach(shown) { c in
                    NavigationLink {
                        LicenseTextView(component: c, text: catalog.text(for: c))
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name)
                            Text(c.version.isEmpty ? c.license : "\(c.version) · \(c.license)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

/// One licence text, selectable.
struct LicenseTextView: View {
    let component: LicenseCatalog.Component
    let text: LicenseCatalog.Text?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(text?.name ?? component.license)
                    .font(.headline)
                Text(text?.text ?? "The licence text is missing.")
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle(component.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
