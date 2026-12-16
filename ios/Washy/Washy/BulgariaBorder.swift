// Answers "is this point in Bulgaria?" using a simplified outline of the country.
// A plain lat/lon rectangle is not enough: it also covers parts of Romania, Serbia,
// North Macedonia, Greece and Turkey.
enum BulgariaBorder {
    // The border as a list of corners, going clockwise from the mouth of the Timok
    // river (north-west corner). The last corner connects back to the first one.
    // Accurate to a few km. Where unsure, the line is pushed slightly outwards,
    // so towns right next to the border are never cut off.
    // The Black Sea side runs out at sea, so every coastal town is inside.
    // "(lat:, lon:)" is a tuple with named parts, like a small namedtuple in Python.
    static let outline: [(lat: Double, lon: Double)] = [
        // North: the Danube (border with Romania)
        (44.24, 22.68), (44.02, 22.96), (43.82, 22.98), (43.86, 23.25),
        (43.82, 23.60), (43.80, 23.80), (43.76, 24.00), (43.72, 24.40),
        (43.74, 24.80), (43.72, 25.00), (43.65, 25.35), (43.70, 25.60),
        (43.80, 25.85), (43.90, 26.00), (44.04, 26.35), (44.10, 26.65),
        (44.15, 27.00), (44.16, 27.28),
        // North-east: land border with Romania (Dobrudzha) down to the sea
        (43.99, 27.70), (43.84, 28.00), (43.77, 28.25), (43.75, 28.60),
        // East: out at sea along the Black Sea coast
        (43.60, 28.75), (43.30, 28.70), (43.10, 28.10), (42.70, 28.05),
        (42.40, 27.85), (42.10, 28.10), (41.97, 28.06),
        // South-east: border with Turkey (Strandzha)
        (41.92, 27.55), (42.13, 27.20), (42.02, 26.90), (41.94, 26.60),
        (41.80, 26.40), (41.71, 26.36),
        // South: border with Greece (Rhodopes, Pirin)
        (41.55, 26.25), (41.33, 26.15), (41.30, 25.70), (41.23, 25.30),
        (41.33, 25.10), (41.38, 24.80), (41.55, 24.50), (41.53, 24.15),
        (41.43, 23.90), (41.36, 23.65), (41.38, 23.35), (41.33, 23.20),
        (41.33, 22.93),
        // West: border with North Macedonia
        (41.60, 22.95), (41.85, 22.93), (42.00, 22.92), (42.10, 22.70),
        (42.23, 22.47), (42.32, 22.36),
        // West: border with Serbia
        (42.46, 22.54), (42.58, 22.44), (42.90, 22.60), (42.98, 22.80),
        (43.15, 22.98), (43.30, 22.85), (43.40, 22.70), (43.60, 22.50),
        (43.82, 22.38), (44.00, 22.42), (44.10, 22.55),
    ]

    // "Ray casting": imagine walking from the point straight east, to infinity,
    // and counting how many times you cross the border line.
    // An odd number of crossings means you started inside (you had to leave once),
    // an even number means you started outside (every entry was followed by an exit).
    static func contains(latitude: Double, longitude: Double) -> Bool {
        var inside = false
        // Look at every border segment: from corner "previous" to corner "current".
        // The first segment closes the shape: from the last corner back to the first.
        var previous = outline[outline.count - 1]
        for current in outline {
            // Only segments that pass the point's latitude (one end above, the other
            // not) can be crossed by a ray that goes straight east.
            if (current.lat > latitude) != (previous.lat > latitude) {
                // The longitude where this segment is at the point's latitude
                // (simple straight-line interpolation between its two corners).
                let crossingLon = current.lon
                    + (latitude - current.lat) / (previous.lat - current.lat) * (previous.lon - current.lon)
                // The crossing is on our ray only if it's east of the point
                if longitude < crossingLon {
                    inside.toggle()  // flips true <-> false, like "inside = not inside"
                }
            }
            previous = current
        }
        return inside
    }
}
