import AppKit
import CoreLocation

/// Ultimo clima leido. Se guarda para mostrarlo sin conexion, con su hora.
struct Forecast: Codable, Equatable {
    struct Hour: Codable, Equatable {
        var date: Date
        var temperature: Double
        var code: Int
        var isDay: Bool
    }

    var city: String
    var date: Date
    /// Grados Celsius; se convierten al mostrarlos.
    var temperature: Double
    var code: Int
    var isDay: Bool
    var uv: Double
    /// Kilometros por hora.
    var wind: Double
    var high: Double
    var low: Double
    var hours: [Hour]
}

/// Codigos de estado del tiempo de la OMM, que son los que entrega Open-Meteo.
enum Sky {
    static func symbol(_ code: Int, day: Bool) -> String {
        switch code {
        case 0: return day ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 45, 48: return day ? "sun.haze.fill" : "moon.haze.fill"
        case 51...57: return day ? "cloud.drizzle.fill" : "cloud.moon.rain.fill"
        case 61, 63, 80, 81: return day ? "cloud.rain.fill" : "cloud.moon.rain.fill"
        case 65, 82: return "cloud.heavyrain.fill"
        case 66, 67: return "cloud.sleet.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func title(_ code: Int, day: Bool) -> String {
        switch code {
        case 0: return "Despejado"
        case 1: return day ? "Mayormente soleado" : "Mayormente despejado"
        case 2: return "Parcialmente nublado"
        case 45, 48: return "Niebla"
        case 51...57: return "Llovizna"
        case 61, 63, 80, 81: return "Lluvia"
        case 65, 82: return "Lluvia fuerte"
        case 66, 67: return "Aguanieve"
        case 71...77, 85, 86: return "Nieve"
        case 95...99: return "Tormenta"
        default: return "Nublado"
        }
    }
}

enum Temperature {
    /// La unidad elegida en Ajustes del Sistema, o la de la region.
    static var usesFahrenheit: Bool {
        if let unit = UserDefaults.standard.string(forKey: "AppleTemperatureUnit") { return unit == "Fahrenheit" }
        return Locale.current.measurementSystem == .us
    }

    static func text(_ celsius: Double, fahrenheit: Bool = usesFahrenheit) -> String {
        let value = Int((fahrenheit ? celsius * 9 / 5 + 32 : celsius).rounded())
        return "\(value)°"
    }
}

/// Clima de Open-Meteo, sin clave. La ubicacion aproximada sale de la IP, con country.is;
/// la precisa, de macOS, y solo si el usuario la elige.
final class WeatherService: NSObject, ObservableObject, CLLocationManagerDelegate {
    struct Place: Equatable {
        var city: String
        var latitude: Double
        var longitude: Double
    }

    @Published private(set) var forecast: Forecast?
    /// Se eligio la ubicacion precisa, pero macOS no la permite.
    @Published private(set) var locationDenied = false

    private static let cacheKey = "weather.last"
    private static let interval: TimeInterval = 30 * 60
    private var timer: Timer?
    private var attempt = Date.distantPast
    private var request = 0
    private var lastPrecise: Place?
    /// Espera a que vuelva la red, que al despertar tarda unos segundos.
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForResource = 120
        return URLSession(configuration: configuration)
    }()
    private lazy var manager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.delegate = self
        // Con un kilometro de margen puede salir el municipio vecino.
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        return manager
    }()

    private(set) var paused = false
    private(set) var enabled = false
    private(set) var precise = false

    override init() {
        super.init()
        forecast = Prefs.store.data(forKey: Self.cacheKey).flatMap { try? JSONDecoder().decode(Forecast.self, from: $0) }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.pause() }
        // macOS despierta a ratos con la pantalla apagada; solo cuenta cuando se enciende.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return }
                self?.resume()
            }
        }
    }

    /// Para las imagenes de las pruebas, sin conexion.
    convenience init(preview: Forecast) {
        self.init()
        forecast = preview
    }

    func configure(enabled: Bool, precise: Bool) {
        guard enabled != self.enabled || precise != self.precise else { return }
        self.enabled = enabled
        self.precise = precise
        locationDenied = false
        stop()
        if enabled, !paused { start() }
    }

    private func start() {
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in self?.refresh() }
        refresh()
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        // Descarta lo que este en camino.
        request += 1
    }

    /// Con la Mac dormida no se consulta nada, para no gastar bateria.
    func pause() {
        guard !paused else { return }
        paused = true
        stop()
        Log.app.notice("clima en pausa")
    }

    /// Al despertar se pide otro enseguida.
    func resume() {
        guard paused else { return }
        paused = false
        Log.app.notice("clima reanudado")
        if enabled { start() }
    }

    /// Al abrir la pagina: si el dato es viejo se pide otro, sin insistir si recien fallo.
    func refreshIfOld() {
        guard enabled, !paused, Date().timeIntervalSince(forecast?.date ?? .distantPast) > 15 * 60,
              Date().timeIntervalSince(attempt) > 60 else { return }
        refresh()
    }

    private func refresh() {
        attempt = Date()
        request += 1
        guard precise else { return approximate(request) }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorized, .authorizedAlways: manager.requestLocation()
        default:
            locationDenied = true
            approximate(request)
        }
    }

    // MARK: Ubicacion

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard enabled, !paused, precise, manager.authorizationStatus != .notDetermined else { return }
        locationDenied = false
        refresh()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard enabled, !paused, precise, let location = locations.last else { return }
        let id = request
        CLGeocoder().reverseGeocodeLocation(location) { [weak self] places, _ in
            let city = places?.first?.locality ?? places?.first?.administrativeArea ?? self?.lastPrecise?.city ?? "Tu ubicación"
            let place = Place(city: city, latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
            self?.lastPrecise = place
            self?.load(place, id)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Log.app.error("ubicacion: \(error.localizedDescription, privacy: .public)")
        guard enabled, !paused, precise else { return }
        // Recien despierta puede no haber ubicacion: sirve la ultima, antes que estimarla por la IP.
        if let place = lastPrecise { load(place, request) } else { approximate(request) }
    }

    private func approximate(_ id: Int) {
        guard let url = URL(string: "https://api.country.is/?fields=city,subdivision,location") else { return }
        get(url, id) { [weak self] data in
            guard let place = Self.place(data) else { return Log.app.error("clima: no se pudo leer la ubicacion aproximada") }
            self?.load(place, id)
        }
    }

    static func place(_ data: Data) -> Place? {
        struct Answer: Decodable {
            struct Location: Decodable { var latitude: Double; var longitude: Double }
            var city: String?
            var subdivision: String?
            var country: String?
            var location: Location?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), let location = answer.location else { return nil }
        return Place(city: answer.city ?? answer.subdivision ?? answer.country ?? "", latitude: location.latitude, longitude: location.longitude)
    }

    // MARK: Clima

    /// Con dos decimales, cerca de un kilometro, alcanza para el clima.
    static func url(for place: Place) -> URL? {
        var parts = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        parts?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.2f", place.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.2f", place.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day,wind_speed_10m,uv_index"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "1"),
            URLQueryItem(name: "forecast_hours", value: "24"),
            URLQueryItem(name: "past_hours", value: "24"),
        ]
        return parts?.url
    }

    private func load(_ place: Place, _ id: Int) {
        guard let url = Self.url(for: place) else { return }
        get(url, id) { [weak self] data in
            guard let forecast = Self.forecast(data, city: place.city, now: Date()) else {
                return Log.app.error("clima: respuesta inesperada")
            }
            self?.forecast = forecast
            if let saved = try? JSONEncoder().encode(forecast) { Prefs.store.set(saved, forKey: Self.cacheKey) }
            Log.app.notice("clima actualizado, \(forecast.hours.count) horas")
        }
    }

    static func forecast(_ data: Data, city: String, now: Date) -> Forecast? {
        struct Answer: Decodable {
            struct Current: Decodable {
                var temperature_2m: Double; var weather_code: Int; var is_day: Int; var wind_speed_10m: Double; var uv_index: Double?
            }
            struct Hourly: Decodable { var time: [Double]; var temperature_2m: [Double?]; var weather_code: [Int?]; var is_day: [Int] }
            struct Daily: Decodable { var temperature_2m_max: [Double?]; var temperature_2m_min: [Double?] }
            var current: Current
            var hourly: Hourly
            var daily: Daily
        }
        guard let a = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        let count = [a.hourly.time.count, a.hourly.temperature_2m.count, a.hourly.weather_code.count, a.hourly.is_day.count].min() ?? 0
        let hours = (0..<count).compactMap { i -> Forecast.Hour? in
            guard let temperature = a.hourly.temperature_2m[i], let code = a.hourly.weather_code[i] else { return nil }
            return Forecast.Hour(date: Date(timeIntervalSince1970: a.hourly.time[i]), temperature: temperature, code: code,
                                 isDay: a.hourly.is_day[i] == 1)
        }
        let current = a.current.temperature_2m
        return Forecast(city: city, date: now, temperature: current, code: a.current.weather_code, isDay: a.current.is_day == 1,
                        uv: a.current.uv_index ?? 0, wind: a.current.wind_speed_10m,
                        high: (a.daily.temperature_2m_max.first ?? nil) ?? current, low: (a.daily.temperature_2m_min.first ?? nil) ?? current,
                        hours: hours)
    }

    private func get(_ url: URL, _ id: Int, _ done: @escaping (Data) -> Void) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        // Sin nombre de la app ni datos del equipo.
        request.setValue("WeatherClient/1.0", forHTTPHeaderField: "User-Agent")
        session.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                // Cambio la ubicacion o se apago mientras tanto.
                guard let self = self, self.enabled, self.request == id else { return }
                guard let data = data, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    return Log.app.error("clima sin respuesta: \(error?.localizedDescription ?? "codigo inesperado", privacy: .public)")
                }
                done(data)
            }
        }.resume()
    }
}

extension Forecast {
    /// Horas que siguen a la actual, para que un dato viejo no muestre horas pasadas.
    func upcoming(_ count: Int, after now: Date) -> [Hour] {
        Array(hours.filter { $0.date > now }.prefix(count))
    }

    func past(_ count: Int, until now: Date) -> [Hour] {
        Array(hours.filter { $0.date <= now }.suffix(count))
    }

    /// Para la vista previa de Ajustes, mientras no haya un dato real.
    static let sample: Forecast = {
        let start = (Date().timeIntervalSince1970 / 3600).rounded(.down) * 3600
        let hours = (-24...8).map { i -> Hour in
            Hour(date: Date(timeIntervalSince1970: start + Double(i) * 3600),
                 temperature: 18 + 4 * sin(Double(i) / 24 * 2 * .pi), code: [0, 2, 3, 61][(i + 24) % 4], isDay: true)
        }
        return Forecast(city: "Tu ciudad", date: Date(), temperature: 18, code: 2, isDay: true, uv: 4, wind: 8, high: 22, low: 14, hours: hours)
    }()
}
