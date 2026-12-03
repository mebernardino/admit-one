/// Encodes a coordinate as a geohash, the location format Ticketmaster's
/// `geoPoint` search filter expects. Each character narrows the area further;
/// 9 characters pins a spot to within a few meters.
enum Geohash {
    private static let alphabet = Array("0123456789bcdefghjkmnpqrstuvwxyz")

    static func encode(latitude: Double, longitude: Double, precision: Int = 9) -> String {
        var latitudeRange = (-90.0, 90.0)
        var longitudeRange = (-180.0, 180.0)
        var hash = ""
        var bits = 0
        var bitCount = 0
        var isLongitudeBit = true

        while hash.count < precision {
            if isLongitudeBit {
                let middle = (longitudeRange.0 + longitudeRange.1) / 2
                bits <<= 1
                if longitude >= middle {
                    bits |= 1
                    longitudeRange.0 = middle
                } else {
                    longitudeRange.1 = middle
                }
            } else {
                let middle = (latitudeRange.0 + latitudeRange.1) / 2
                bits <<= 1
                if latitude >= middle {
                    bits |= 1
                    latitudeRange.0 = middle
                } else {
                    latitudeRange.1 = middle
                }
            }
            isLongitudeBit.toggle()
            bitCount += 1
            if bitCount == 5 {
                hash.append(alphabet[bits])
                bits = 0
                bitCount = 0
            }
        }
        return hash
    }
}
