// Facts Point fetches itself before asking Claude, so a question like "what's the weather?" takes
// one model run instead of three (think, hand a fetch to a helper, answer). Only with web search on.
// Weather comes from Open-Meteo (no key); the request carries a latitude and longitude, nothing else.

import Foundation

enum LiveFacts {
    private static let placeKey = "askPlace"   // "name|lat|lon"

    struct Place { let name: String; let lat: Double; let lon: Double }

    /// Where "outside" is. Set once (Claude saves it the first time it works it out), or in words: "I'm in Austin now".
    static var place: Place? {
        get {
            let p = (UserDefaults.standard.string(forKey: placeKey) ?? "").components(separatedBy: "|")
            guard p.count == 3, let lat = Double(p[1]), let lon = Double(p[2]) else { return nil }
            return Place(name: p[0], lat: lat, lon: lon)
        }
        set {
            if let p = newValue { UserDefaults.standard.set("\(p.name)|\(p.lat)|\(p.lon)", forKey: placeKey) }
            else { UserDefaults.standard.removeObject(forKey: placeKey) }
        }
    }

    /// Is this about the weather, and if it names a place ("weather in Tokyo"), which.
    static func weatherQuestion(_ q: String) -> (asks: Bool, place: String?) {
        let s = q.lowercased()
        guard s.range(of: #"\b(weather|forecast|temperature|raining|rain|snow|snowing|umbrella|jacket|sunny|windy|how (hot|cold|warm)|degrees outside)\b"#,
                      options: .regularExpression) != nil, s.count < 160 else { return (false, nil) }
        if let r = q.range(of: #"\b(?:in|at|for) ([A-Z][\p{L}.'-]+(?:[ ,]+[A-Z][\p{L}.'-]+){0,3})"#, options: .regularExpression) {
            let name = q[r].split(separator: " ", maxSplits: 1).last.map(String.init) ?? ""
            if !["Fahrenheit", "Celsius", "Point"].contains(name) { return (true, name) }
        }
        return (true, nil)
    }

    private static func get(_ url: String, timeout: TimeInterval = 3) -> [String: Any]? {
        guard let u = URL(string: url) else { return nil }
        var req = URLRequest(url: u, timeoutInterval: timeout)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let done = DispatchSemaphore(value: 0)
        var out: [String: Any]?
        URLSession.shared.dataTask(with: req) { data, _, _ in
            if let data { out = try? JSONSerialization.jsonObject(with: data) as? [String: Any] }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 0.5)
        return out
    }

    static func geocode(_ name: String) -> Place? {
        guard let q = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let r = (get("https://geocoding-api.open-meteo.com/v1/search?name=\(q)&count=1")?["results"] as? [[String: Any]])?.first,
              let lat = r["latitude"] as? Double, let lon = r["longitude"] as? Double else { return nil }
        let parts = [r["name"] as? String, r["admin1"] as? String].compactMap { $0 }
        return Place(name: parts.isEmpty ? name : parts.joined(separator: ", "), lat: lat, lon: lon)
    }

    static let codes: [Int: String] = [
        0: "clear", 1: "mostly clear", 2: "partly cloudy", 3: "overcast", 45: "fog", 48: "freezing fog",
        51: "light drizzle", 53: "drizzle", 55: "heavy drizzle", 61: "light rain", 63: "rain", 65: "heavy rain",
        66: "freezing rain", 67: "heavy freezing rain", 71: "light snow", 73: "snow", 75: "heavy snow", 77: "snow grains",
        80: "light showers", 81: "showers", 82: "violent showers", 85: "snow showers", 86: "heavy snow showers",
        95: "thunderstorm", 96: "thunderstorm with hail", 99: "thunderstorm with heavy hail",
    ]

    /// The forecast as a few plain lines, or nil if it couldn't be had (then Claude looks it up as before).
    static func weather(at p: Place) -> String? {
        let url = "https://api.open-meteo.com/v1/forecast?latitude=\(p.lat)&longitude=\(p.lon)"
            + "&current=temperature_2m,apparent_temperature,weather_code,wind_speed_10m,precipitation"
            + "&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max,weather_code"
            + "&temperature_unit=fahrenheit&wind_speed_unit=mph&timezone=auto&forecast_days=2"
        guard let d = get(url), let c = d["current"] as? [String: Any], let day = d["daily"] as? [String: Any] else { return nil }
        func n(_ v: Any?) -> String { (v as? Double).map { String(Int($0.rounded())) } ?? "?" }
        func word(_ v: Any?) -> String { (v as? Int).flatMap { codes[$0] } ?? (v as? Double).flatMap { codes[Int($0)] } ?? "unknown" }
        func at(_ key: String, _ i: Int) -> Any? { (day[key] as? [Any]).flatMap { $0.indices.contains(i) ? $0[i] : nil } }
        var out = "Weather in \(p.name), fetched just now from Open-Meteo:\n"
        out += "- Now: \(word(c["weather_code"])), \(n(c["temperature_2m"]))°F, feels like \(n(c["apparent_temperature"]))°F, wind \(n(c["wind_speed_10m"])) mph\n"
        for (i, label) in ["Today", "Tomorrow"].enumerated() {
            out += "- \(label): \(word(at("weather_code", i))), high \(n(at("temperature_2m_max", i)))°F, low \(n(at("temperature_2m_min", i)))°F, "
                + "\(n(at("precipitation_probability_max", i)))% chance of rain\n"
        }
        return out
    }

    /// What to put in front of the prompt for this question, and the line to show while fetching it.
    static func status(for question: String) -> String? {
        Ask.webOn && weatherQuestion(question).asks ? "Checking the weather…" : nil
    }

    static func fetch(for question: String) -> String? {
        guard Ask.webOn else { return nil }
        let w = weatherQuestion(question)
        guard w.asks, let p = w.place.flatMap(geocode) ?? (w.place == nil ? place : nil), let text = weather(at: p) else { return nil }
        return "\nPoint already looked this up for you, live. Answer from it in one or two plain sentences and don't look it up again:\n" + text + "\n"
    }
}
