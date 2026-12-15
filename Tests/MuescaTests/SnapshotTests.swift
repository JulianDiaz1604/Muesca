import AppKit
import SwiftUI
import Testing
@testable import Muesca

/// Dibuja la isla a PNG para compararla a ojo. Solo corre si se define
/// MUESCA_SNAPSHOTS con la carpeta de salida.
@Suite struct SnapshotTests {
    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MUESCA_SNAPSHOTS"] != nil))
    func renderStates() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MUESCA_SNAPSHOTS"]!)
        let media = NowPlaying()
        media.track = Track(app: "Music", title: "Running Up That Hill (A Deal With God)",
                            artist: "Kate Bush", duration: 300, position: 70, playing: true,
                            shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
        media.artwork = NSImage(size: NSSize(width: 100, height: 100), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            NSColor.systemPurple.setFill()
            rect.insetBy(dx: 18, dy: 18).fill()
            return true
        }
        media.artworkColor = .systemPurple
        media.waves = media.artwork.flatMap { ArtworkColor.waves(of: $0) }
        let settings = testPrefs()
        let timers = ClockTimers(preview: ClockTimer(id: "a", duration: 60, state: .paused(remaining: 50)))
        let model = IslandModel(settings: settings, media: media, weather: WeatherService(preview: .sample),
                                timers: timers)
        model.hasNotch = true
        model.still = true
        model.notchSize = CGSize(width: 224, height: 38)

        for state in ["compact", "expanded", "hover", "sound", "output", "charging", "classic", "focus", "workout", "smart", "focusoff",
                      "cancellation", "transparency", "quiet", "timer", "weather", "weatherdetailed"] {
            model.expanded = ["expanded", "weather", "weatherdetailed"].contains(state)
            model.page = state.hasPrefix("weather") ? .weather : .music
            settings.activities = state == "timer"
            settings.weatherDetailed = state == "weatherdetailed"
            model.hovering = state == "hover"
            switch state {
            case "sound": model.hud = HUD(symbol: "airpodspro", title: "Volumen", value: 0.45)
            case "output": model.hud = HUD(symbol: "laptopcomputer", detail: "Integrado")
            case "charging": model.hud = HUD(title: "Cargando", detail: "85%", charge: 0.85)
            case "classic":
                settings.batteryStyle = .classic
                model.hud = HUD(title: "Cargando", detail: "85%", charge: 0.85)
            case "focus": model.hud = HUD(symbol: "moon.fill", detail: "On", symbolColor: Color(nsColor: .systemIndigo), isOn: true)
            case "workout": model.hud = HUD(symbol: "figure.run", detail: "On", symbolColor: Color(nsColor: .systemGreen), isOn: true)
            case "smart": model.hud = HUD(symbol: "apple.intelligence", detail: "On", symbolColor: Color(nsColor: .systemPurple), isOn: true)
            case "focusoff": model.hud = HUD(symbol: "moon.fill", detail: "Off", symbolColor: .white.opacity(0.45), isOn: false)
            case "cancellation": model.hud = HUD(symbol: "airpodsmax", listening: .cancellation)
            case "transparency": model.hud = HUD(symbol: "airpodsmax", listening: .transparency)
            case "quiet": model.hud = HUD(symbol: "airpodsmax", listening: .off)
            default: model.hud = nil
            }
            let view = IslandView(model: model, media: media)
                .frame(width: 624, height: 320)
                .background(.white)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try data.write(to: folder.appendingPathComponent("\(state).png"))
        }

        // Un asistente en la isla, con la musica y el temporizador a los lados.
        settings.activities = true
        for (name, kind, tokens, end) in [("claude", AssistantTurn.Kind.code, 1234, nil), ("waiting", .code, 1234, nil),
                                          ("desktop", .desktop, 98_765, nil), ("done", .code, 0, 82.0),
                                          ("codex", .codex, 842, nil)] {
            let start = Date().addingTimeInterval(-82)
            let turn = AssistantTurn(id: "a", kind: kind, start: start, tokens: tokens, end: end.map(start.addingTimeInterval), waiting: name == "waiting")
            let model = IslandModel(settings: settings, media: media, timers: timers, assistants: Assistants(preview: turn))
            model.hasNotch = true
            model.still = true
            model.notchSize = CGSize(width: 221, height: 38)
            let renderer = ImageRenderer(content: IslandView(model: model, media: media).frame(width: 624, height: 60).background(.white))
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try data.write(to: folder.appendingPathComponent("\(name).png"))
        }

        // El circulo a medio salir de la isla.
        for progress in [0.3, 0.5, 0.7, 0.85] {
            let view = ZStack(alignment: .topLeading) {
                Color.white
                Drop(progress: progress, height: 38).offset(x: 80)
                NotchShape(top: 11.5, bottom: 14).fill(.black).frame(width: 103, height: 38).offset(x: -11.5)
            }
            .frame(width: 160, height: 60)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try data.write(to: folder.appendingPathComponent("drop\(Int(progress * 100)).png"))
        }
    }
}
