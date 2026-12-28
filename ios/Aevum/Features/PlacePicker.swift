import CoreLocation
import ImageIO
import MapKit
import SwiftUI

/// Looks places up in Apple Maps. Only the words somebody types for a place go
/// there, and the point in a photo when they are asked where it was taken.
enum PlaceFinder {
    static func places(named text: String) async -> [Place] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        guard let response = try? await MKLocalSearch(request: request).start() else { return [] }
        return response.mapItems.prefix(12).map { place($0) }
    }

    /// Where a photo's file says it was taken, with a name for it when Maps has one.
    static func place(inPhoto data: Data) async -> Place? {
        guard let point = coordinate(inPhoto: data) else { return nil }
        let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
        let found = try? await MKReverseGeocodingRequest(location: location)?.mapItems.first
        guard let found else { return nil }
        let name = found.addressRepresentations?.cityWithContext ?? place(found).name
        return Place(name: name, latitude: point.latitude, longitude: point.longitude)
    }

    private static func place(_ item: MKMapItem) -> Place {
        let point = item.location.coordinate
        let address = item.addressRepresentations?.fullAddress(includingRegion: true, singleLine: true)
        let name = [item.name, address].compactMap { $0 }.filter { !$0.isEmpty }
        // "Whitby" and "Whitby, England" are one place and not two names for it.
        let full = name.count == 2 && name[1].localizedStandardContains(name[0]) ? name[1] : name.joined(separator: ", ")
        return Place(name: full.isEmpty ? "On the map" : full, latitude: point.latitude, longitude: point.longitude)
    }

    static func coordinate(inPhoto data: Data) -> (latitude: Double, longitude: Double)? {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
            let latitude = gps[kCGImagePropertyGPSLatitude] as? Double,
            let longitude = gps[kCGImagePropertyGPSLongitude] as? Double
        else { return nil }
        let isSouth = gps[kCGImagePropertyGPSLatitudeRef] as? String == "S"
        let isWest = gps[kCGImagePropertyGPSLongitudeRef] as? String == "W"
        let place = Place(name: "", latitude: isSouth ? -latitude : latitude, longitude: isWest ? -longitude : longitude)
        // A camera without a signal writes zeros, which is a spot in the Atlantic.
        return latitude == 0 && longitude == 0 ? nil : place.point
    }
}

/// A row in a form that opens the search for a place.
struct PlaceRow: View {
    let title: String
    @Binding var place: Place?
    @State private var isPicking = false

    var body: some View {
        Button {
            isPicking = true
        } label: {
            LabeledContent(title) {
                Text(place?.name ?? "Add").foregroundStyle(place == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $isPicking) { PlacePicker(title: title, place: $place) }
    }
}

private struct PlacePicker: View {
    let title: String
    @Binding var place: Place?

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var found: [Place] = []

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                if !typed.isEmpty {
                    Section {
                        Button { choose(Place(name: String(typed.prefix(200)))) } label: {
                            Label("Use “\(typed)” as written", systemImage: "text.cursor")
                        }
                    } footer: {
                        Text("For a place that isn't on the map. It won't get a pin.")
                    }
                }
                if !found.isEmpty {
                    Section("On the map") {
                        ForEach(found, id: \.self) { place in
                            Button { choose(place) } label: {
                                Label {
                                    Text(place.name).foregroundStyle(Color.primary)
                                } icon: {
                                    Image(systemName: "mappin")
                                }
                            }
                        }
                    }
                }
                if place != nil {
                    Section {
                        Button("Remove \(place?.name ?? "")", role: .destructive) { choose(nil) }
                    }
                }
            }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Town, village or address")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } } }
            // Waits for a pause in the typing before it asks Maps.
            .task(id: typed) {
                guard typed.count > 1 else {
                    found = []
                    return
                }
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                let places = await PlaceFinder.places(named: typed)
                if !Task.isCancelled { found = places }
            }
        }
    }

    private func choose(_ choice: Place?) {
        place = choice
        dismiss()
    }
}
