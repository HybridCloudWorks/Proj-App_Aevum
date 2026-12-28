import PhotosUI
import SwiftUI

/// Opens the photo library. What was picked goes to `addsToArchive`.
struct AddPhotosButton: View {
    @Binding var picked: [PhotosPickerItem]

    var body: some View {
        PhotosPicker(
            selection: $picked,
            maxSelectionCount: 30,
            matching: .images,
            preferredItemEncoding: .current
        ) {
            Label("Add photos", systemImage: "plus")
        }
    }
}

extension View {
    /// Adds what somebody picked, and says so when something didn't fit.
    func addsToArchive(_ picked: Binding<[PhotosPickerItem]>) -> some View {
        modifier(ArchiveIntake(picked: picked))
    }
}

private struct ArchiveIntake: ViewModifier {
    /// What happened to the photos somebody picked, when not all of them were added.
    private struct Shortfall {
        var unreadable = 0
        var withoutRoom = 0
    }

    @Binding var picked: [PhotosPickerItem]
    @Environment(FamilySession.self) private var session
    @Environment(Purchases.self) private var purchases
    @State private var shortfall: Shortfall?
    @State private var isChoosingPlan = false

    func body(content: Content) -> some View {
        content
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                Task { await add(items) }
            }
            .alert(
                title(of: shortfall),
                isPresented: Binding(get: { shortfall != nil }, set: { if !$0 { shortfall = nil } }),
                presenting: shortfall
            ) { shortfall in
                if shortfall.withoutRoom > 0, canGetPlan {
                    Button("See the family plan") { isChoosingPlan = true }
                }
                Button("OK", role: .cancel) {}
            } message: { shortfall in
                Text(message(about: shortfall))
            }
            .sheet(isPresented: $isChoosingPlan) {
                Task { await purchases.refresh() }
            } content: {
                PlanView()
            }
    }

    private var canGetPlan: Bool { purchases.isOffered && session.plan?.isActive() != true }

    private func title(of shortfall: Shortfall?) -> String {
        guard let shortfall else { return "" }
        return shortfall.withoutRoom > 0
            ? "The archive is full"
            : "\(shortfall.unreadable) of those couldn't be added"
    }

    private func message(about shortfall: Shortfall) -> String {
        guard shortfall.withoutRoom > 0 else { return "They couldn't be read as photos." }
        let room = StorageAllowance.text(session.allowance)
        let plan = StorageAllowance.text(StorageAllowance.withPlan)
        return "It has room for \(room), and \(shortfall.withoutRoom) of the photos you picked didn't fit. "
            + (canGetPlan
                ? "The family plan makes room for \(plan). You can also delete photos you don't need."
                : "Delete photos you don't need to make room.")
    }

    /// One at a time, so thirty full-size photos never sit in memory together.
    private func add(_ items: [PhotosPickerItem]) async {
        var result = Shortfall()
        for (index, item) in items.enumerated() {
            guard
                let data = try? await item.loadTransferable(type: Data.self),
                let image = try? await Task.detached(operation: { try PreparedImage(data: data) }).value
            else {
                result.unreadable += 1
                continue
            }
            guard session.hasRoom(for: image) else {
                result.withoutRoom = items.count - index
                break
            }
            await session.upload(image)
        }
        if result.unreadable + result.withoutRoom > 0 { shortfall = result }
    }
}
