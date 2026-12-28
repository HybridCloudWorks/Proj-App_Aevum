import SwiftUI

/// Repairs a photo while somebody looks on. The result is kept beside the original.
struct RepairView: View {
    let photo: Photo

    @Environment(FamilySession.self) private var session
    @Environment(ImageStore.self) private var images
    @Environment(\.dismiss) private var dismiss
    @State private var runner = ActionRunner()
    @State private var repair = PhotoRepair()
    @State private var data: Data?
    @State private var before: UIImage?
    @State private var after: UIImage?
    @State private var showsOriginal = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    picture
                        .frame(maxWidth: .infinity)
                        .frame(height: 320)
                        .listRowInsets(EdgeInsets())
                    Picker("Show", selection: $showsOriginal) {
                        Text("Original").tag(true)
                        Text("Repaired").tag(false)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Toggle("Bring back light and color", isOn: $repair.restoresFading)
                    Toggle("Take out the yellow", isOn: $repair.removesYellow)
                    Toggle("Sharpen", isOn: $repair.sharpens)
                    LabeledContent("Dust and grain") {
                        Slider(value: $repair.dust, in: 0...1) { Text("Dust and grain") }.frame(maxWidth: 200)
                    }
                } footer: {
                    Text("The original stays untouched. The repaired copy is kept next to it and takes up space of its own. Everything happens on this device, and nothing is made up.")
                }
            }
            .navigationTitle("Repair")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { Task { if await runner.run(save) { dismiss() } } }
                        .disabled(after == nil)
                }
            }
            .disabled(runner.isRunning)
        }
        .errorAlert(runner)
        .task {
            await runner.run {
                guard let path = photo.originalPath else { throw AevumError.unreadableImage }
                before = try await images.image(at: path, maximumPixels: 1200)
                data = try await images.data(at: path)
            }
        }
        // Moving the slider asks for many pictures. Only the last one counts.
        .task(id: Preview(repair: repair, isReady: data != nil)) {
            guard let data else { return }
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let repair = repair
            let image = await Task.detached { await repair.image(from: data, maximumPixels: 1200) }.value
            if !Task.isCancelled { after = image }
        }
    }

    private struct Preview: Hashable {
        let repair: PhotoRepair
        let isReady: Bool
    }

    @ViewBuilder
    private var picture: some View {
        if let image = showsOriginal ? before : after ?? before {
            Image(uiImage: image).resizable().scaledToFit()
                .accessibilityLabel(showsOriginal ? "The original" : "The repaired photo")
        } else {
            ProgressView()
        }
    }

    private func save() async throws {
        guard let data else { throw AevumError.unreadableImage }
        let repair = repair
        let file = try await Task.detached { try await repair.file(from: data) }.value
        try await session.keep(file, asRepairOf: photo)
    }
}
