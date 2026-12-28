import SwiftUI

/// Runs something that can fail, disables the screen's buttons meanwhile, and
/// shows what went wrong in plain words.
@MainActor
@Observable
final class ActionRunner {
    private(set) var isRunning = false
    var error: AevumError?

    /// Returns true when the work succeeded.
    @discardableResult
    func run(_ work: () async throws -> Void) async -> Bool {
        guard !isRunning else { return false }
        isRunning = true
        defer { isRunning = false }
        do {
            try await work()
            return true
        } catch is CancellationError {
            return false
        } catch {
            self.error = error as? AevumError ?? .unavailable
            return false
        }
    }
}

extension View {
    func errorAlert(_ runner: ActionRunner) -> some View {
        alert(
            "That didn't work",
            isPresented: Binding(get: { runner.error != nil }, set: { if !$0 { runner.error = nil } }),
            presenting: runner.error
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { error in
            Text(error.localizedDescription)
        }
    }
}

extension Color {
    /// Behind the tree. Vision Pro windows are glass, which should show through.
    static var canvas: Color {
        #if os(visionOS)
        .clear
        #else
        Color(.systemGroupedBackground)
        #endif
    }
}

extension ShapeStyle where Self == AnyShapeStyle {
    /// A card on the canvas.
    static var card: AnyShapeStyle {
        #if os(visionOS)
        AnyShapeStyle(.thickMaterial)
        #else
        AnyShapeStyle(Color(.secondarySystemGroupedBackground))
        #endif
    }

    /// Behind a person's initials. Tinted letters are hard to read on glass, so
    /// Vision Pro gets white ones on the full color.
    static var initialsBackground: AnyShapeStyle {
        #if os(visionOS)
        AnyShapeStyle(.tint)
        #else
        AnyShapeStyle(.tint.opacity(0.15))
        #endif
    }

    static var initials: AnyShapeStyle {
        #if os(visionOS)
        AnyShapeStyle(.white)
        #else
        AnyShapeStyle(.tint)
        #endif
    }
}

extension View {
    /// Answers to a pointer on iPad and to a look on Vision Pro.
    func highlightsOnHover(cornerRadius: CGFloat) -> some View {
        contentShape(.hoverEffect, .rect(cornerRadius: cornerRadius)).hoverEffect()
    }
}

/// A photo from the archive, loaded when it comes on screen.
struct StoredImage: View {
    let path: String?
    let maximumPixels: Int
    var contentMode: ContentMode = .fill
    /// Shows only this face, given as parts of the picture.
    var face: CGRect?

    @Environment(ImageStore.self) private var images
    @State private var picture: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let picture {
                Image(uiImage: picture).resizable().aspectRatio(contentMode: contentMode)
            } else {
                Rectangle().fill(.quaternary)
                if failed {
                    Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
        }
        .task(id: [path, face.map { "\($0)" }]) {
            picture = nil
            failed = false
            guard let path else {
                failed = true
                return
            }
            do {
                let whole = try await images.image(at: path, maximumPixels: maximumPixels)
                picture = face.flatMap { whole.portrait(of: $0) } ?? whole
            } catch {
                failed = !Task.isCancelled
            }
        }
    }
}

private extension UIImage {
    func portrait(of face: CGRect) -> UIImage? {
        guard let cgImage, face.width > 0, face.height > 0 else { return nil }
        let picture = CGSize(width: cgImage.width, height: cgImage.height)
        let pixels = CGRect(
            x: face.minX * picture.width, y: face.minY * picture.height,
            width: face.width * picture.width, height: face.height * picture.height
        )
        return cgImage.cropping(to: pixels.portraitCrop(in: picture).integral).map { UIImage(cgImage: $0) }
    }
}

/// A round portrait, or the person's initials.
struct Portrait: View {
    let person: Person
    let size: CGFloat

    @Environment(FamilySession.self) private var session

    var body: some View {
        Group {
            if let photo = session.portrait(of: person) {
                if let face = photo.faces.first(where: { $0.personID == person.id })?.area, face.width > 0 {
                    // Enough of the picture for the face alone to be sharp.
                    StoredImage(
                        path: photo.screenPath, maximumPixels: min(max(Int(size * 1.6 / face.width), 600), 2000), face: face
                    )
                } else {
                    StoredImage(path: photo.gridPath, maximumPixels: Int(size * 3))
                }
            } else {
                ZStack {
                    Rectangle().fill(.initialsBackground)
                    if person.initials.isEmpty {
                        Image(systemName: "person.fill").foregroundStyle(.initials)
                    } else {
                        Text(person.initials)
                            .font(.system(size: size * 0.38, weight: .semibold, design: .serif))
                            .foregroundStyle(.initials)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

/// Lets the owner keep something to themselves.
struct HiddenSection: View {
    @Binding var isHidden: Bool
    var footer = "Whoever owns the archive after you will see it too."

    var body: some View {
        Section {
            Toggle("Only I can see this", systemImage: "eye.slash", isOn: $isHidden)
        } footer: {
            Text(footer)
        }
    }
}

/// Says that relatives don't see this.
struct HiddenBadge: View {
    var body: some View {
        Label("Only you can see this", systemImage: "eye.slash").font(.footnote).foregroundStyle(.secondary)
    }
}

struct PersonRow: View {
    let person: Person

    var body: some View {
        HStack(spacing: 12) {
            Portrait(person: person, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(person.name)
                    if person.isHidden { Image(systemName: "eye.slash").font(.footnote).foregroundStyle(.secondary).accessibilityLabel("Only you can see this") }
                }
                if let lifeSpan = person.lifeSpan {
                    Text(lifeSpan).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
