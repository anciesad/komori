import Testing
import KomoriCore

struct WeatherCityTests {
  @Test func cityOnly() {
    let row: [String: Any] = ["name": "Москва", "admin1": "Регион", "country": "Страна",
                              "latitude": 55.7558, "longitude": 37.6173, "timezone": "Europe/Moscow"]
    #expect(WeatherCity.results([row, row]) == [WeatherCity(name: "Москва", lat: "55.756", lon: "37.617")])
    #expect(WeatherCity.results([row], zone: "Asia/Tokyo").isEmpty)
    var other = row
    other["latitude"] = 56.1
    #expect(WeatherCity.results([row, other]).count == 2)
  }

  @Test func ignoresMissingOrInvalidCoordinates() {
    let rows: [[String: Any]] = [
      ["name": "A", "longitude": 15.0],
      ["name": "B", "latitude": 91.0, "longitude": 15.0],
      ["name": "C", "latitude": 0.0, "longitude": -181.0]
    ]
    #expect(WeatherCity.results(rows).isEmpty)
  }
}
