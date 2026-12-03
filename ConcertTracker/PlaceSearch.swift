import MapKit

enum PlaceSearchError: LocalizedError {
    case notFound

    var errorDescription: String? {
        "Couldn't find that place. Try a ZIP code, a city like \"Champaign, IL\", or a full address."
    }
}

/// A place the user typed, as a point on the map.
struct SearchPlace: Codable, Equatable {
    var name: String
    var latitude: Double
    var longitude: Double
}

/// Looks up a ZIP code, city, or address with Apple Maps. Needs no location permission.
enum PlaceSearch {
    static func find(_ query: String) async throws -> SearchPlace {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty, let request = MKGeocodingRequest(addressString: trimmedQuery) else {
            throw PlaceSearchError.notFound
        }
        guard let mapItem = try? await request.mapItems.first else {
            throw PlaceSearchError.notFound
        }
        let coordinate = mapItem.location.coordinate
        return SearchPlace(
            name: mapItem.addressRepresentations?.cityWithContext ?? mapItem.name ?? trimmedQuery,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
    }
}
