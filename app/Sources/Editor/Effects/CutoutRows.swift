import PhotosUI
import SwiftUI

nonisolated extension Cutout {
    var isKnown: Bool { by == Cutout.person || by == Cutout.wall }

    static func name(_ c: Cutout?) -> String {
        guard let c else { return "As recorded" }
        switch c.behind {
        case .nothing: return "Removed"
        case .blur: return "Blurred"
        case .color: return "A colour"
        case .picture: return "A picture"
        case .other: return "From a newer version"
        }
    }

    /// Chosen under "Take out": the person's surroundings start blurred, a wall just goes.
    static func choosing(_ by: String, from cutout: Cutout?) -> Cutout {
        guard var next = cutout else {
            return Cutout(by: by, behind: by == person ? .blur(amount: 0.5) : .nothing)
        }
        next.by = by
        return next
    }
}

nonisolated extension Behind {
    enum Kind: String, CaseIterable, Sendable {
        case nothing = "Nothing"
        case blur = "Blur"
        case color = "Colour"
        case picture = "Picture…"
    }

    var kind: Kind? {
        switch self {
        case .nothing: .nothing
        case .blur: .blur
        case .color: .color
        case .picture: .picture
        case .other: nil
        }
    }
}

/// Green screen (desktop CutoutRows.svelte): what is taken out of the picture and what shows there.
struct CutoutRows: View {
    let model: EditorModel
    let cutout: Cutout?
    /// What was recorded, with its background still there, to choose the wall's colour on.
    let picture: UIImage?
    /// What shows where the background was.
    let under: String
    let id: String
    let onChange: (_ coalesce: String?, _ change: @escaping (Cutout?) -> Cutout?) -> Void
    let onEnd: () -> Void
    var onAll: (() -> Void)?

    @State private var choosing = false
    @State private var picked: PhotosPickerItem?

    private var people: Bool { model.state?.finds_people ?? false }

    private func change(_ coalesce: String? = nil, _ f: @escaping (inout Cutout) -> Void) {
        onChange(coalesce) {
            guard var next = $0 else { return nil }
            f(&next)
            return next
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MenuRow(
                title: "Take out", selection: cutout.map { $0.isKnown ? $0.by : "other" } ?? "none",
                choices: choices, id: "\(id)-by"
            ) { by in
                guard by != "other" else { return }
                onChange(nil) { by == "none" ? nil : Cutout.choosing(by, from: $0) }
            }
            if let cutout, cutout.by == Cutout.wall { wall(cutout) }
            if let cutout, cutout.isKnown { behind(cutout) }
            if !people {
                PanelNote(
                    "People can't be found on this device. In front of a wall of one colour, this works everywhere."
                )
            }
            if cutout != nil, let onAll {
                PanelButton(title: "Use on All Clips", id: "\(id)-all", action: onAll)
            }
        }
        .photosPicker(isPresented: $choosing, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task {
                let file = await model.addAsset {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw BackgroundImageFile.Failure.notAnImage
                    }
                    return data
                }
                if let file { change { $0.behind = .picture(file: file) } }
            }
        }
    }

    private var choices: [(value: String, label: String)] {
        var out = [("none", "Nothing")]
        if people || cutout?.by == Cutout.person { out.append((Cutout.person, "What Is Behind the Person")) }
        out.append((Cutout.wall, "A Coloured Wall"))
        if let cutout, !cutout.isKnown { out.append(("other", "From a Newer Version")) }
        return out
    }

    @ViewBuilder private func wall(_ c: Cutout) -> some View {
        ColorWell(title: "Colour of the wall", color: c.color, id: "\(id)-wall") { v in
            change("cutout-color") { $0.color = v }
        }
        if let picture {
            WallPicture(picture: picture, id: "\(id)-pick") { v in change { $0.color = v } }
            PanelNote("Or tap the wall in the picture.")
        }
        slider("reach", "How much goes", c.reach) { $0.reach = $1 }
        slider("soft", "Soft edges", c.soft) { $0.soft = $1 }
    }

    @ViewBuilder private func behind(_ c: Cutout) -> some View {
        Text("Behind").font(.subheadline.weight(.semibold))
        ChoiceGrid(
            items: Behind.Kind.allCases, minWidth: 120, label: \.rawValue,
            spoken: { "Behind: \($0.rawValue)" },
            isOn: { $0 == c.behind.kind }, id: { "\(id)-behind-\($0)" },
            pick: { kind in
                switch kind {
                case .nothing: change { $0.behind = .nothing }
                case .blur: change { $0.behind = .blur(amount: 0.5) }
                case .color: change { $0.behind = .color(Rgba(0.1, 0.11, 0.14, 1)) }
                case .picture: choosing = true
                }
            })
        switch c.behind {
        case .nothing: PanelNote("\(under) shows there.")
        case .blur(let amount):
            slider("blur", "Blur", amount) { $0.behind = .blur(amount: $1) }
        case .color(let color):
            ColorWell(title: "Colour", color: color, id: "\(id)-behind-colour") { v in
                change("cutout-behind") { $0.behind = .color(v) }
            }
        case .picture, .other: EmptyView()
        }
    }

    private func slider(
        _ key: String, _ title: String, _ value: Double, _ set: @escaping (inout Cutout, Double) -> Void
    ) -> some View {
        EditSlider(
            title: title, value: value, range: 0...1, step: 0.01, format: CameraPanel.percent,
            id: "\(id)-\(key)", onChange: { v in change("cutout-\(key)") { set(&$0, v) } }, onEnd: onEnd)
    }
}

/// A picture that gives the colour under a tap.
private struct WallPicture: View {
    let picture: UIImage
    let id: String
    let onPick: (Rgba) -> Void

    var body: some View {
        Image(uiImage: picture).resizable()
            .aspectRatio(contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: 180)
            .overlay {
                GeometryReader { g in
                    Color.white.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { at in
                            let size = Self.fitted(picture.size, in: g.size)
                            let x = (at.x - (g.size.width - size.width) / 2) / size.width
                            let y = (at.y - (g.size.height - size.height) / 2) / size.height
                            if let c = Self.colour(of: picture, x: x, y: y) { onPick(c) }
                        }
                }
            }
            .accessibilityElement()
            .accessibilityLabel("As it was recorded")
            .accessibilityHint("Takes the colour of its middle")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if let c = Self.colour(of: picture, x: 0.5, y: 0.5) { onPick(c) } }
            .accessibilityIdentifier(id)
    }

    nonisolated static func fitted(_ size: CGSize, in room: CGSize) -> CGSize {
        let k = min(room.width / max(size.width, 1), room.height / max(size.height, 1))
        return CGSize(width: size.width * k, height: size.height * k)
    }

    nonisolated static func colour(of image: UIImage, x: Double, y: Double) -> Rgba? {
        image.cgImage.flatMap { WallColour.around(x: x, y: y, in: $0) }
    }
}

nonisolated enum WallColour {
    /// The middle of the few points around a place (fractions of the picture): one alone can be
    /// noise.
    static func around(x: Double, y: Double, in image: CGImage) -> Rgba? {
        guard (0...1).contains(x), (0...1).contains(y) else { return nil }
        let side = 7
        let at = CGRect(
            x: (x * Double(image.width)).rounded() - 3, y: (y * Double(image.height)).rounded() - 3,
            width: Double(side), height: Double(side))
        guard let part = image.cropping(to: at),
            let ctx = CGContext(
                data: nil, width: part.width, height: part.height, bitsPerComponent: 8,
                bytesPerRow: part.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        func middle(_ c: Int) -> Double {
            let v = (0..<part.width * part.height).map { data[$0 * 4 + c] }.sorted()
            return Double(v[v.count / 2]) / 255
        }
        return Rgba(middle(0), middle(1), middle(2), 1)
    }
}
