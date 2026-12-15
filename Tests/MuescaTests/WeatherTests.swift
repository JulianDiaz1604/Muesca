import Foundation
import Testing
@testable import Muesca

@Suite struct WeatherTests {
    private let answer = """
    {"current":{"time":1000,"temperature_2m":13.6,"weather_code":2,"is_day":1,"wind_speed_10m":7.4,"uv_index":3.2},
     "hourly":{"time":[0,3600,7200],"temperature_2m":[13,14.4,null],"weather_code":[2,61,0],"is_day":[1,1,0]},
     "daily":{"time":[0],"temperature_2m_max":[19.1],"temperature_2m_min":[8.3]}}
    """

    @Test func readsTheForecast() throws {
        let f = try #require(WeatherService.forecast(Data(answer.utf8), city: "Lima", now: Date(timeIntervalSince1970: 1000)))
        #expect(f.city == "Lima")
        #expect(f.temperature == 13.6 && f.high == 19.1 && f.low == 8.3)
        // La hora sin temperatura se descarta.
        #expect(f.hours.count == 2)
        #expect(f.upcoming(6, after: f.date).map(\.code) == [61])
        #expect(WeatherService.forecast(Data("{}".utf8), city: "", now: Date()) == nil)
    }

    @Test func readsTheApproximatePlace() {
        let full = #"{"ip":"1.2.3.4","country":"PE","city":"Lima","location":{"latitude":-12.04318,"longitude":-77.02824}}"#
        let place = WeatherService.place(Data(full.utf8))
        #expect(place?.city == "Lima")
        #expect(WeatherService.place(Data(#"{"country":"PE"}"#.utf8)) == nil)
    }

    @Test func sendsARoundedLocation() throws {
        let url = try #require(WeatherService.url(for: .init(city: "Lima", latitude: -12.04318, longitude: -77.02824)))
        #expect(url.absoluteString.contains("latitude=-12.04&longitude=-77.03"))
        #expect(!url.absoluteString.contains("Lima"))
    }

    @Test func formatsTemperatures() {
        #expect(Temperature.text(13.6, fahrenheit: false) == "14°")
        #expect(Temperature.text(0, fahrenheit: true) == "32°")
        #expect(Temperature.text(-0.4, fahrenheit: false) == "0°")
    }

    @Test func theCurveStaysInside() {
        let points = TemperatureCurve.points([10, 20, 15], in: CGSize(width: 100, height: 20))
        #expect(points == [CGPoint(x: 0, y: 20), CGPoint(x: 50, y: 0), CGPoint(x: 100, y: 10)])
        #expect(TemperatureCurve.points([10], in: CGSize(width: 100, height: 20)).isEmpty)
    }

    @Test func sleepingPausesTheWeather() {
        let service = WeatherService(preview: .sample)
        service.pause()
        #expect(service.paused)
        service.resume()
        #expect(!service.paused)
    }

    @Test func nightHasItsOwnIcon() {
        #expect(Sky.symbol(0, day: true) != Sky.symbol(0, day: false))
        #expect(Sky.title(95, day: true) == "Tormenta")
    }
}
