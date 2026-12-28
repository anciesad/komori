import Foundation

/// Display only the locality. Identically named towns remain independently selectable.
public struct WeatherCity: Equatable, Sendable {
  public let name: String
  public let lat: String
  public let lon: String

  public init(name: String, lat: String, lon: String) {
    self.name = name
    self.lat = lat
    self.lon = lon
  }

  public static func results(_ rows: [[String: Any]], zone: String? = nil) -> [Self] {
    var seen = Set<String>()
    return rows.compactMap { row in
      guard let name = row["name"] as? String, !name.isEmpty,
            let lat = row["latitude"] as? Double, let lon = row["longitude"] as? Double,
            (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
      if let zone, !ZoneRule.same(row["timezone"] as? String ?? "", zone) { return nil }
      let city = Self(name: name, lat: String(format: "%.3f", lat), lon: String(format: "%.3f", lon))
      return seen.insert(city.lat + "," + city.lon).inserted ? city : nil
    }
  }
}
