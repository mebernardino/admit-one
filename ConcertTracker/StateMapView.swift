import MapKit
import SwiftUI

/// The outline of each US state, for drawing and tapping states on a map.
/// Shapes come from USStateOutlines.json, derived from US Census Bureau
/// boundary data (public domain) via the PublicaMundi MappingAPI project.
struct USStateOutlines {
    /// One closed outline of a state; states with islands have several.
    struct Shape: Identifiable {
        let id: String
        let stateCode: String
        let coordinates: [CLLocationCoordinate2D]
    }

    let shapes: [Shape]

    static let bundled = USStateOutlines(bundle: .main)

    init(bundle: Bundle) {
        guard let url = bundle.url(forResource: "USStateOutlines", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let outlines = try? JSONDecoder().decode([String: [[[Double]]]].self, from: data)
        else {
            shapes = []
            return
        }
        shapes = outlines.sorted { $0.key < $1.key }.flatMap { code, polygons in
            polygons.enumerated().map { index, points in
                Shape(
                    id: "\(code)-\(index)",
                    stateCode: code,
                    // The file stores [longitude, latitude], as GeoJSON does.
                    coordinates: points.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) }
                )
            }
        }
    }

    /// The state containing a point on the map, if any.
    func stateCode(at point: CLLocationCoordinate2D) -> String? {
        shapes.first { Self.contains(point, in: $0.coordinates) }?.stateCode
    }

    /// Ray casting: a point is inside a shape if a line from it crosses the edge an odd number of times.
    static func contains(_ point: CLLocationCoordinate2D, in polygon: [CLLocationCoordinate2D]) -> Bool {
        var isInside = false
        var previous = polygon.count - 1
        for current in polygon.indices {
            let a = polygon[current], b = polygon[previous]
            if (a.latitude > point.latitude) != (b.latitude > point.latitude) {
                let crossingLongitude = (b.longitude - a.longitude) * (point.latitude - a.latitude) / (b.latitude - a.latitude) + a.longitude
                if point.longitude < crossingLongitude { isInside.toggle() }
            }
            previous = current
        }
        return isInside
    }
}

/// A US map where tapping a state selects or deselects it.
struct StateMapView: View {
    @Binding var selectedCodes: [String]

    /// The app's ink color, named directly because map shapes don't always pick up the accent color.
    private static let highlight = Color("AccentColor")

    private let outlines = USStateOutlines.bundled
    /// Starts on the lower 48; Alaska and Hawaii are a pan away.
    private let startingPosition = MapCameraPosition.region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 39, longitude: -96),
        span: MKCoordinateSpan(latitudeDelta: 30, longitudeDelta: 60)
    ))

    var body: some View {
        MapReader { map in
            Map(initialPosition: startingPosition, interactionModes: [.pan, .zoom]) {
                ForEach(outlines.shapes) { shape in
                    let isSelected = selectedCodes.contains(shape.stateCode)
                    MapPolygon(coordinates: shape.coordinates)
                        .foregroundStyle(isSelected ? Self.highlight.opacity(0.55) : Color.gray.opacity(0.12))
                        .stroke(isSelected ? Self.highlight : Color.secondary.opacity(0.6), lineWidth: 1)
                }
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
            .onTapGesture { location in
                guard let coordinate = map.convert(location, from: .local),
                      let code = outlines.stateCode(at: coordinate)
                else { return }
                selectedCodes = USState.toggling(code, in: selectedCodes)
            }
        }
    }
}
