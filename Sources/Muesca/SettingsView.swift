import AppKit
import Collaboration
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, updates, island, glass, activities, media, weather, shelf, calendar, notices, calls, assistants, sound, devices, focus, lockScreen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .updates: return "Actualizaciones"
        case .island: return "Comportamiento"
        case .glass: return "Vidrio"
        case .activities: return "Actividades"
        case .media: return "Música"
        case .weather: return "Clima"
        case .shelf: return "Portapapeles"
        case .calendar: return "Calendario"
        case .notices: return "Notificaciones"
        case .calls: return "Llamadas"
        case .assistants: return "Asistentes"
        case .sound: return "Volumen y brillo"
        case .devices: return "Batería y audio"
        case .focus: return "Concentración"
        case .lockScreen: return "Bloqueo"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gear"
        case .updates: return "arrow.down.circle.fill"
        case .island: return "cursorarrow.motionlines"
        case .glass: return "square.on.square.fill"
        case .activities: return "circle.grid.2x1.fill"
        case .media: return "play.fill"
        case .weather: return "cloud.fill"
        case .shelf: return "tray.fill"
        case .calendar: return "calendar"
        case .notices: return "bell.fill"
        case .calls: return "phone.fill"
        case .assistants: return "sparkles"
        case .sound: return "sun.max.fill"
        case .devices: return "bolt.fill"
        case .focus: return "moon.fill"
        case .lockScreen: return "lock.fill"
        }
    }

    /// Funciones en prueba: vienen apagadas y llevan una etiqueta.
    var isBeta: Bool { self == .calls }

    /// Textos de las opciones, para el buscador.
    var keywords: [String] {
        switch self {
        case .general: return ["Abrir al iniciar sesion", "Icono en la barra de menu", "Vibracion", "Intensidad", "Recorrido inicial", "Ayuda", "Gestos", "Restablecer"]
        case .updates: return ["Version", "Novedades", "Registro de cambios", "Buscar", "Instalar automaticamente", "Actualizacion automatica"]
        case .island:
            return ["Abrir con el mouse", "Demora", "Cerrar", "Esperar", "Pantalla", "Ocultar la app en uso", "Primer plano",
                    "Ocultar en pantalla completa", "Ocultar en capturas", "Redondear las esquinas inferiores"]
        case .glass: return ["Estilo", "Claro", "Escarchado", "Nativo", "Tinte", "Caratula de vidrio", "Isla de vidrio", "Desenfocar el fondo"]
        case .activities: return ["Música", "Audífonos", "Parlantes", "Temporizadores", "Reloj", "Circulo", "Asistente", "Prioridad", "En la isla", "Mover", "Gesto", "Abrir la app", "Vibrar al terminar"]
        case .media:
            return ["Reproductor", "Reproduccion", "Fuente", "Apps", "Navegador", "Chrome", "Safari", "YouTube", "Video", "Spotify", "Music", "Boton izquierdo", "Favorito", "Aleatorio", "Repetir",
                    "Pausar", "Ondas", "Sonido real", "Caratula animada", "Contenido explicito"]
        case .weather: return ["Vista detallada", "Ubicacion precisa", "Temperatura", "Pronostico"]
        case .shelf: return ["Estante", "Archivos", "Arrastrar", "Compartir", "Guardados", "Transcripciones"]
        case .calendar: return ["Proxima reunion", "Cita", "Videollamada", "Entrar"]
        case .notices: return ["Mensajes", "WhatsApp", "Avisos", "Duracion", "Al hacer clic", "Mostrar el mensaje al llegar", "Autoprevisualizar", "Foto", "Vista previa", "Abrir la app", "Ocultar el aviso de macOS"]
        case .calls: return ["Transcribir", "Transcripción", "Idioma", "Notas", "WhatsApp", "FaceTime", "iPhone", "Telefono", "Meet", "Teams", "Zoom", "Discord", "Skype", "Slack", "Navegador",
                             "Llamada entrante", "Aceptar", "Rechazar", "Colgar", "Silenciar", "Microfono", "Camara", "Compartir pantalla", "Vibrar", "Ondas"]
        case .assistants: return ["Claude Code", "Claude Desktop", "Codex", "Grok", "Iconos", "Tokens", "Avisar cuando espera", "Avisar al terminar"]
        case .sound: return ["Color de la cancion", "Etiqueta", "Icono", "Nombre", "Duracion", "Aviso de macOS", "Sonido", "Pantalla"]
        case .devices: return ["Dispositivos", "Cargador", "Estilo", "Audifonos", "Parlantes", "Salida de audio", "Modo de escucha", "Duracion", "Icono", "Animado en 3D"]
        case .focus: return ["No molestar", "Permitir", "Modo"]
        case .lockScreen: return ["Reproductor", "Pantalla de bloqueo", "Letra", "Caratula animada", "Efecto de profundidad", "Clima", "Baterias", "Concentracion", "Mostrar la isla",
                                   "Mantener la pantalla encendida", "Apagar despues de", "Posicion", "Ajuste de la letra", "Sonido al bloquear", "Sonido al desbloquear", "Volumen"]
        }
    }

    func matches(_ query: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return true }
        return ([title] + keywords).contains {
            $0.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    static let groups: [(String?, [SettingsSection])] = [
        (nil, [.general, .updates]),
        ("Isla", [.island, .glass, .activities]),
        ("Contenido", [.media, .weather, .shelf, .calendar]),
        ("Avisos", [.notices, .calls, .assistants, .sound, .devices, .focus]),
        ("Pantalla de bloqueo", [.lockScreen])
    ]
}

/// Seccion elegida. No se usa @State porque su macro no viene en Command Line Tools.
final class SettingsSelection: ObservableObject {
    @Published var section = SettingsSection.general
    @Published var query = ""
}

enum SettingsWindow {
    static func make(settings: Prefs, weather: WeatherService, media: NowPlaying, meetings: Meetings, shelf: FileShelf, selection: SettingsSelection) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsStyle.size),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Ajustes de Muesca"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear

        let glass = NSVisualEffectView()
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .followsWindowActiveState
        let host = NSHostingView(rootView: SettingsView(settings: settings, weather: weather, player: media, meetings: meetings, shelf: shelf, selection: selection))
        host.sizingOptions = []
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.addSubview(host)
        window.contentView = glass
        // Una barra vacia deja los botones de la ventana a la altura de la barra lateral.
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
        window.center()
        return window
    }
}

struct SettingsView: View {
    @ObservedObject var settings: Prefs
    @ObservedObject var weather: WeatherService
    let player: NowPlaying
    @ObservedObject var meetings: Meetings
    let shelf: FileShelf
    @ObservedObject var selection: SettingsSelection

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: SettingsStyle.sidebar)
            Rectangle().fill(.white.opacity(0.1)).frame(width: 0.5)
            detail
        }
        .frame(width: SettingsStyle.size.width, height: SettingsStyle.size.height)
        .background(Color(white: 0.196).opacity(0.5))
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Barra lateral

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.45))
                TextField("", text: $selection.query).textFieldStyle(.plain).font(.system(size: 13))
                    .accessibilityLabel("Buscar")
                    .background(alignment: .leading) {
                        // El texto de ayuda propio del campo sale oscuro sobre este fondo.
                        if selection.query.isEmpty { Text("Buscar").font(.system(size: 13)).foregroundStyle(.white.opacity(0.45)) }
                    }
            }
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(.white.opacity(0.07), in: Capsule())
            .padding(.horizontal, 6)
            .padding(.bottom, 10)

            ScrollView(showsIndicators: false) { list }
        }
        .padding(.top, 57)
        .padding(.horizontal, 10)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(SettingsSection.groups, id: \.1) { title, sections in
                let visible = sections.filter { $0.matches(selection.query) }
                if !visible.isEmpty {
                    if let title = title {
                        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.28))
                            .padding(.leading, 6).padding(.top, 11).padding(.bottom, 1)
                    }
                    ForEach(visible) { row($0) }
                }
            }
        }
        .padding(.bottom, 14)
    }

    private func row(_ section: SettingsSection) -> some View {
        Button { selection.section = section } label: {
            HStack(spacing: 8) {
                Image(systemName: section.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 7.5, style: .continuous).strokeBorder(.white.opacity(0.1)) }
                Text(section.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                if section.isBeta { BetaBadge() }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 34)
            .background(.white.opacity(selection.section == section ? 0.1 : 0),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 1)
    }

    // MARK: Detalle

    private var detail: some View {
        ZStack(alignment: .topLeading) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 17) { content(selection.section) }
                    .padding(.horizontal, 20)
                    .padding(.top, 106)
                    .padding(.bottom, 24)
            }
            .id(selection.section)
            .mask {
                // El contenido desaparece antes de llegar al titulo, sea cual sea el alto de la ventana.
                VStack(spacing: 0) {
                    Color.clear.frame(height: 88)
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 18)
                    Color.black
                }
            }
            HStack(spacing: 10) {
                Image(systemName: selection.section.symbol).font(.system(size: 22, weight: .semibold))
                Text(selection.section.title).font(.system(size: 23, weight: .bold))
                if selection.section.isBeta { BetaBadge() }
            }
            .padding(.leading, 20)
            .padding(.top, 56)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func content(_ section: SettingsSection) -> some View {
        switch section {
        case .general: general
        case .media: media
        case .weather: climate
        case .activities: activities
        case .notices: notices
        case .calls: calls
        case .sound: sound
        case .devices: devices
        case .lockScreen: lockScreen
        case .assistants: assistants
        case .glass: glass
        case .updates: UpdatesSettings(settings: settings)
        case .island: island
        case .shelf: ShelfSettings(settings: settings, shelf: shelf)
        case .calendar: CalendarSettings(settings: settings, meetings: meetings)
        case .focus: focus
        }
    }

    @ViewBuilder
    private var general: some View {
        VStack(spacing: 3) {
            Image(nsImage: Self.avatar).resizable().scaledToFill()
                .frame(width: 85, height: 85).clipShape(Circle())
                .padding(.top, 12)
                .padding(.bottom, 7)
            Text(NSFullUserName()).font(.system(size: 17, weight: .bold))
            Text("Muesca \(Self.version)").font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
        }
        .padding(.bottom, 11)
        Card {
            SwitchRow(title: "Abrir al iniciar sesión", isOn: Binding(
                get: { settings.launchAtLogin }, set: { settings.launchAtLogin = $0 }))
            RowDivider()
            SwitchRow(title: "Icono en la barra de menú", isOn: $settings.menuBarIcon)
        }
        GroupTitle("Vibración")
        Card {
            SwitchRow(title: "Vibrar con los gestos", isOn: $settings.hapticFeedback)
            if settings.hapticFeedback {
                RowDivider()
                MenuRow(title: "Intensidad", selection: $settings.hapticStrength,
                        options: [(.soft, "Suave"), (.medium, "Media"), (.hard, "Fuerte")])
                    // Una muestra de la intensidad elegida.
                    .onChange(of: settings.hapticStrength) { _, strength in strength.play() }
            }
        }
        GroupTitle("Ayuda")
        Card {
            HStack {
                RowLabel(title: "Recorrido inicial")
                Spacer()
                Button("Repetir") { Prefs.tour.send() }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 12).frame(height: 26)
                    .background(.white.opacity(0.12), in: Capsule())
                    .accessibilityLabel("Repetir el recorrido inicial")
            }
            .frame(height: 52)
        }
        Caption("La isla te enseña a mover las actividades, abrirla y cambiar de página.")
        Button { confirmReset() } label: {
            Text("Restablecer todos los ajustes")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color(red: 1, green: 0.5, blue: 0.5))
                .frame(maxWidth: .infinity).frame(height: 50)
                .background(Color.red.opacity(0.22), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
        Caption("Vuelve a los valores iniciales. No cambia el inicio automático.")
    }

    @ViewBuilder
    private var island: some View {
        GroupTitle("Abrir y cerrar").padding(.top, -9)
        Card {
            SwitchRow(title: "Abrir con el mouse", isOn: $settings.expandOnHover)
            if settings.expandOnHover {
                RowDivider()
                SliderRow(title: "Abrir tras", value: $settings.hoverDelay, range: 0...1, step: 0.1, label: delay(settings.hoverDelay))
            }
            RowDivider()
            SliderRow(title: "Cerrar tras", value: $settings.closeDelay, range: 0...4, step: 0.5, label: delay(settings.closeDelay))
        }
        Caption("Al sacar el mouse, la isla abierta espera ese tiempo por si vuelves. Un clic en otro lado la cierra enseguida.")
        GroupTitle("Dónde aparece")
        Card {
            MenuRow(title: "Pantalla", symbol: "display", selection: $settings.displayChoice,
                    options: [(.all, "Todas"), (.builtIn, "Integrada"), (.main, "Principal")])
        }
        GroupTitle("Cuándo se oculta")
        Card {
            SwitchRow(title: "En pantalla completa", isOn: $settings.hideInFullscreen)
            RowDivider()
            SwitchRow(title: "En capturas de pantalla", isOn: $settings.hideFromCapture)
            RowDivider()
            SwitchRow(title: "Ocultar la app en uso", isOn: $settings.hideFrontApp)
        }
        Caption("Con «Ocultar la app en uso», la isla cerrada no muestra la música, los mensajes, los temporizadores ni los asistentes de la app que tienes en primer plano. Vuelven al cambiar de app.")
        GroupTitle("Forma de la pantalla")
        Card { SwitchRow(title: "Redondear las esquinas inferiores", isOn: $settings.roundCorners) }
        Caption("Solo en la pantalla con notch. Vuelven a ser rectas en pantalla completa.")
    }

    private func delay(_ seconds: Double) -> String { seconds == 0 ? "Al instante" : String(format: "%.1f s", seconds) }

    @ViewBuilder
    private var media: some View {
        Card { SwitchRow(title: "Reproductor", isOn: $settings.mediaPlayer) }.padding(.bottom, 7)
        Card {
            VStack(alignment: .leading, spacing: 12) {
                RowLabel(title: "Fuente")
                HStack(spacing: 0) {
                    source(.auto, "Automática", bundle: nil)
                    source(.spotify, "Spotify", bundle: "com.spotify.client")
                    source(.music, "Music", bundle: "com.apple.Music")
                }
                .frame(height: 110)
                .background { Scene() }
                .padding(.horizontal, -7)
            }
            .padding(.top, 14)
            .padding(.bottom, 10)
        }
        Caption("Automática muestra lo que esté sonando en las apps que elijas. Con Spotify o Music solo se muestra esa app.")
        if settings.mediaPlayer && settings.musicSource == .auto { PlayersCard(settings: settings) }
        Card {
            VStack(alignment: .leading, spacing: 12) {
                RowLabel(title: "Botón izquierdo").padding(.top, 5)
                RowDivider()
                HStack(spacing: 11) {
                    Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                        GridRow { left(.favorite, "star.fill", "Favorito"); left(.shuffle, "shuffle", "Aleatorio") }
                        GridRow { left(.repeating, "repeat", "Repetir"); left(.none, "nosign", "Ninguno") }
                    }
                    preview
                }
                .padding(.horizontal, -7)
            }
            .padding(.vertical, 11)
            if settings.leftButton == .favorite {
                RowDivider()
                SwitchRow(title: "Usar el color de la canción", isOn: $settings.favoriteMatchesSong)
            }
        }
        if settings.leftButton == .favorite { Caption("Los favoritos solo funcionan con Music.") }
        Card { SwitchRow(title: "Carátula animada", isOn: $settings.islandMotion) }
        Caption("Se ve con la isla abierta, si el álbum la tiene en Apple Music. Para buscarla se envían el título y el artista a Apple.")
        Card {
            SwitchRow(title: "Etiqueta de contenido explícito", isOn: $settings.explicitBadge)
            if settings.explicitBadge {
                RowDivider()
                SwitchRow(title: "Usar el color de la canción", isOn: $settings.explicitMatchesSong)
            }
        }
        Caption("Se busca en el catálogo de Apple, que recibe el título y el artista. Como no distingue la edición que suena, también marca la versión censurada.")
        Card { SwitchRow(title: "Ondas con el sonido real", isOn: $settings.liveWaves) }
        Caption("Al encenderlo, macOS pide permiso para grabar el audio del sistema. Muesca solo escucha mientras suena la música, no guarda nada, y sin permiso las ondas siguen con su animación.")
        Card {
            SwitchRow(title: "Ocultar al pausar", isOn: $settings.collapseOnPause)
            if settings.collapseOnPause {
                RowDivider()
                SliderRow(title: "Después de", value: $settings.pauseLinger, range: 0...10, step: 1,
                          label: settings.pauseLinger == 0 ? "Al instante" : "\(Int(settings.pauseLinger)) s")
            }
        }
    }

    @ViewBuilder
    private var climate: some View {
        WeatherView(forecast: weather.forecast ?? .sample, detailed: settings.weatherDetailed, preview: true, animated: false)
            .frame(height: 211)
            .background { Scene() }
            .padding(.top, 11)
        Card { SwitchRow(title: "Clima", isOn: $settings.weather) }
        Caption("Con la isla abierta, desliza a un lado para pasar de la música al clima.")
            .padding(.top, 6)
        GroupTitle("Apariencia").padding(.top, -5)
        Card { SwitchRow(title: "Vista detallada", symbol: "cloud.sun.fill", isOn: $settings.weatherDetailed) }
        Caption("Agrega máxima, mínima, viento y la temperatura de las últimas 24 horas.")
        GroupTitle("Ubicación").padding(.top, -5)
        Card { SwitchRow(title: "Ubicación precisa", symbol: "location.fill", isOn: $settings.weatherPrecise) }
        Caption(weather.locationDenied
                ? "macOS no permite usar la ubicación, así que se usa la aproximada. Se cambia en Ajustes del Sistema, Privacidad y seguridad, Localización."
                : "Usa la ubicación de tu Mac. Apagada, la ciudad se estima por tu IP con country.is. El clima es de Open-Meteo.com (CC BY 4.0).")
    }

    @ViewBuilder
    private var activities: some View {
        Scene()
            .frame(height: 131)
            .overlay(alignment: .top) {
                NotchShape(top: 8, bottom: 12).fill(.black).frame(width: 222, height: 34)
                    .overlay {
                        HStack {
                            Artwork(image: nil, size: 20)
                            Spacer()
                            Waveform(active: false, image: nil, bars: 5).frame(height: 11)
                        }
                        .padding(.horizontal, 18)
                    }
                    .background(alignment: .topTrailing) {
                        ActivityBall(item: settings.activities && settings.timerActivity ? Self.sampleTimer : nil, notchHeight: 34)
                            .offset(x: -8)
                    }
                    .offset(x: -20)
            }
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            .padding(.top, 11)
        Card { SwitchRow(title: "Varias actividades", isOn: $settings.activities) }
        Caption("Las actividades se separan en un círculo al lado de la isla.")
        GroupTitle("Actividades").padding(.top, -5)
        Card {
            SwitchRow(title: "Música", symbol: "music.note", isOn: $settings.musicActivity)
            RowDivider()
            SwitchRow(title: "Temporizadores de Reloj", symbol: "timer", isOn: $settings.timerActivity)
            RowDivider()
            SwitchRow(title: "Audífonos y parlantes", symbol: "airpodspro", isOn: $settings.outputActivity)
        }
        Caption("La música y los audífonos aparecen junto a un asistente de código. Los temporizadores, junto a lo que haya en la isla.")
        GroupTitle("Prioridad").padding(.top, -5)
        Card {
            MenuRow(title: "En la isla", selection: Binding(get: { settings.activityOrder.kinds[0] },
                                                             set: { settings.activityOrder = settings.activityOrder.first($0) }),
                    options: [(.assistant, "Asistente"), (.music, "Música"), (.timer, "Temporizador")])
        }
        Caption("Cuando hay varias actividades, esta ocupa la isla y las demás van a los costados. Desliza dos dedos sobre la isla hacia un lado para llevar la actividad allí y traer la de ese costado.")
        GroupTitle("Comportamiento").padding(.top, -5)
        Card {
            SwitchRow(title: "Abrir la app al hacer clic", isOn: $settings.activityOpensApp)
            RowDivider()
            SwitchRow(title: "Vibrar al terminar", isOn: $settings.timerHaptics)
        }
        Caption("Cuando un temporizador termina, el círculo late en rojo y el trackpad vibra hasta que lo descartes.")
    }

    private static let sampleTimer = BallItem.timer(ClockTimer(id: "muestra", duration: 60, state: .paused(remaining: 42)))

    @ViewBuilder
    private var assistants: some View {
        Scene()
            .frame(height: 131)
            .overlay(alignment: .top) { AssistantPreview(settings: settings) }
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            .padding(.top, 11)
        Card { SwitchRow(title: "Actividad de asistentes", isOn: $settings.assistants) }
        Caption("Mientras Claude, Codex o Grok Build trabajan, la isla muestra cuál es y cuánto lleva.")
        if settings.assistants {
            GroupTitle("Asistentes").padding(.top, -5)
            Card {
                TileRow(title: "Claude Code", detail: installed(.code), connected: reader.isInstalled(.code), isOn: $settings.claudeActivity) {
                    AssistantIcon(style: settings.codeIcon).scaleEffect(0.8)
                }
                RowDivider()
                TileRow(title: "Claude Desktop", detail: installed(.desktop), connected: reader.isInstalled(.desktop), isOn: $settings.desktopActivity) {
                    AssistantIcon(style: settings.desktopIcon).scaleEffect(0.8)
                }
                RowDivider()
                TileRow(title: "Codex", detail: installed(.codex), connected: reader.isInstalled(.codex), isOn: $settings.codexActivity) {
                    Image(systemName: "terminal.fill").font(.system(size: 15))
                }
                RowDivider()
                TileRow(title: "Grok Build", detail: installed(.grok), connected: reader.isInstalled(.grok), isOn: $settings.grokActivity) {
                    AssistantIcon(style: .grok).scaleEffect(0.8)
                }
            }
            Caption("Muesca lee los registros que cada asistente guarda en tu Mac. No cambia su configuración ni envía nada. De Claude Desktop se ven las sesiones de Code, no los chats. De Grok Build se ven los agentes del editor y de su ventana de agentes.")
            GroupTitle("Iconos").padding(.top, -5)
            Card {
                IconRow(title: "Claude Code", selection: $settings.codeIcon)
                RowDivider()
                IconRow(title: "Claude Desktop", selection: $settings.desktopIcon)
            }
            GroupTitle("En la isla").padding(.top, -5)
            Card {
                TileRow(title: "Tokens en vivo", detail: "Los que generó en este pedido", isOn: $settings.assistantTokens) {
                    Text("#").font(.system(size: 15, weight: .medium, design: .monospaced))
                }
                RowDivider()
                TileRow(title: "Avisar cuando espera", detail: "Si te hace una pregunta o pide permiso", isOn: $settings.assistantWaiting) {
                    Image(systemName: "questionmark.bubble.fill").font(.system(size: 14)).foregroundStyle(AssistantIcon.coral)
                }
                RowDivider()
                TileRow(title: "Avisar al terminar", detail: "Una marca ✓ por un par de segundos", isOn: $settings.assistantDone) {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(AssistantView.green)
                }
            }
            Caption("Sin los tokens, la isla muestra el tiempo que lleva.")
        }
    }

    private var reader: Assistants { Assistants() }

    private func installed(_ kind: AssistantTurn.Kind) -> String {
        reader.isInstalled(kind) ? "Conectado" : "No está instalado en esta Mac"
    }

    @ViewBuilder
    private var notices: some View {
        Card { SwitchRow(title: "Notificaciones en la isla", isOn: $settings.notices) }
        Caption("El icono de la app aparece en un círculo a la izquierda de la isla. Solo se ven las que macOS muestra como aviso, así que una concentración también las calla aquí.")
        if settings.notices {
            Card {
                SliderRow(title: "Duración", value: $settings.noticeSeconds, range: 1...10, step: 1, label: "\(Int(settings.noticeSeconds)) s")
                RowDivider()
                MenuRow(title: "Al hacer clic", selection: $settings.noticeTap,
                        options: [(.preview, "Ver el mensaje"), (.open, "Abrir la app")])
                RowDivider()
                SwitchRow(title: "Mostrar el mensaje al llegar", isOn: $settings.noticeAutoPreview)
            }
            Caption("El círculo se queda mientras tengas el mouse encima. El texto se lee con el permiso de Accesibilidad y no se guarda. Sin ese permiso, el clic abre la app. Con «Mostrar el mensaje al llegar», la isla se abre sola con el mensaje durante ese tiempo, y sigue abierta mientras tengas el mouse encima.")
            Card { SwitchRow(title: "Ocultar el aviso de macOS", isOn: $settings.hideSystemNotices) }
            Caption("La notificación se ve solo en la isla y después queda en el Centro de notificaciones. Necesita el permiso de Accesibilidad.")
            Card { SwitchRow(title: "Foto de quien escribe", isOn: $settings.noticeContacts) }
            Caption("En apps como WhatsApp y Mensajes, si esa persona tiene foto en tus Contactos. Al encenderlo, macOS pide permiso para leerlos. Si no hay foto, se ve el icono de la app.")
        }
    }

    @ViewBuilder
    private var calls: some View {
        Card { SwitchRow(title: "Llamadas en la isla", isOn: $settings.calls) }
        Caption("Función beta: puede fallar con algunas apps. Mientras una app de llamadas usa el micrófono, la isla muestra la app y el tiempo. Funciona con WhatsApp, FaceTime, las llamadas del iPhone, Teams, Zoom, Discord, Slack, Webex, Telegram, Signal y Skype. No graba nada.")
        if settings.calls {
            GroupTitle("Qué se detecta").padding(.top, -5)
            Card {
                SwitchRow(title: "Llamadas en el navegador", symbol: "globe", isOn: $settings.callBrowsers)
                RowDivider()
                SwitchRow(title: "Otras apps que usan el micrófono", symbol: "mic.fill", isOn: $settings.callAnyApp)
            }
            Caption("En el navegador, la página dice si es Meet, Teams o Zoom, y la llamada aparece cuando ya entraste, no en la vista previa. Con otras apps, cualquiera que grabe cuenta como llamada, salvo el dictado y Siri.")
            GroupTitle("Llamadas entrantes").padding(.top, -5)
            Card {
                SwitchRow(title: "Mostrar en la isla", symbol: "phone.arrow.down.left.fill", isOn: $settings.callIncoming)
                RowDivider()
                SwitchRow(title: "Vibrar mientras suena", symbol: "iphone.radiowaves.left.and.right", isOn: $settings.callHaptics)
            }
            Caption("Se reconocen por el aviso de la app, si trae botones para aceptar y rechazar, y la isla los pulsa por ti. Necesita el permiso de Accesibilidad. Si una app no los trae, un clic la abre.")
            GroupTitle("Durante la llamada").padding(.top, -5)
            Card {
                SwitchRow(title: "Ondas de la llamada", symbol: "waveform", isOn: $settings.callWaves)
                RowDivider()
                SwitchRow(title: "Botón de la cámara", symbol: "video.fill", isOn: $settings.callCamera)
                RowDivider()
                SwitchRow(title: "Botón de compartir pantalla", symbol: "rectangle.on.rectangle", isOn: $settings.callShare)
            }
            Caption("En las ondas, tu voz va en verde a la izquierda y la de los demás en naranja a la derecha. La primera llamada pide el permiso del micrófono y del sonido de la app. No graba nada.")
            Caption("Los botones aparecen solo si la isla los encuentra en la app. En el navegador, la pestaña de la llamada tiene que estar a la vista. Necesita el permiso de Accesibilidad.")
            Caption("Silenciar usa el botón de la app, y los demás lo ven. Si no lo encuentra, silencia el micrófono de la Mac para todas las apps. Al terminar la llamada el micrófono vuelve a como estaba.")
            TranscriptSettings(settings: settings)
        }
    }

    @ViewBuilder
    private var sound: some View {
        GroupTitle("Mostrar en la isla").padding(.top, -9)
        Card {
            SwitchRow(title: "Brillo", symbol: "display", isOn: $settings.brightnessOverlay)
            RowDivider()
            SwitchRow(title: "Volumen", symbol: "speaker.wave.2.fill", isOn: $settings.volumeOverlay)
        }
        GroupTitle("Apariencia")
        Card {
            SwitchRow(title: "Color de la canción", isOn: $settings.matchSongColor)
            RowDivider()
            SegmentRow(title: "Etiqueta", selection: $settings.labelStyle, options: [(.icon, "Icono"), (.name, "Nombre")])
        }
        Caption("Icono muestra el símbolo de la pantalla o del parlante. Nombre muestra el texto.")
        Card { seconds("Duración", $settings.overlayDuration) }
        Card { SwitchRow(title: "Reemplazar el aviso de macOS", isOn: $settings.replaceSystemHUD) }
        Caption("Necesita el permiso de Accesibilidad.")
    }

    @ViewBuilder
    private var focus: some View {
        Card {
            SwitchRow(title: "Al cambiar el modo", symbol: "moon.fill", isOn: $settings.focusNotice)
        }
        Caption("Lee el cambio en el registro de macOS. Necesita una cuenta de administrador.")
        GroupTitle("Permitir durante la concentración")
        Card {
            SwitchRow(title: "Batería", symbol: "battery.100percent", isOn: $settings.focusAllowsBattery)
            RowDivider()
            SwitchRow(title: "Audífonos y salida", symbol: "headphones", isOn: $settings.focusAllowsAccessories)
            RowDivider()
            SwitchRow(title: "Volumen y brillo", symbol: "speaker.wave.2.fill", isOn: $settings.focusAllowsOverlays)
        }
    }

    @ViewBuilder
    private var devices: some View {
        GroupTitle("Batería").padding(.top, -9)
        Card { SwitchRow(title: "Al conectar el cargador", isOn: $settings.chargerNotice) }
        Card {
            VStack(alignment: .leading, spacing: 12) {
                RowLabel(title: "Estilo")
                HStack(spacing: 10) {
                    battery(.classic, "Clásico")
                    battery(.modern, "Actual")
                }
                .padding(.horizontal, -7)
            }
            .padding(.top, 14)
            .padding(.bottom, 10)
        }
        Card { seconds("Duración", $settings.batteryDuration) }
        GroupTitle("Accesorios")
        Card {
            SwitchRow(title: "Al conectar audífonos", isOn: $settings.accessoryNotice)
            RowDivider()
            SwitchRow(title: "Al cambiar la salida", isOn: $settings.outputNotice)
            RowDivider()
            SwitchRow(title: "Al cambiar el modo de escucha", isOn: $settings.listeningNotice)
            RowDivider()
            seconds("Duración", $settings.accessoryDuration)
        }
        Card {
            VStack(alignment: .leading, spacing: 12) {
                RowLabel(title: "Icono de los audífonos")
                HStack(spacing: 10) {
                    headphones(true, "Animado en 3D")
                    headphones(false, "Plano")
                }
                .padding(.horizontal, -7)
            }
            .padding(.top, 14)
            .padding(.bottom, 10)
            if settings.headphones3D {
                RowDivider()
                SwitchRow(title: "También en el reproductor", isOn: $settings.playerHeadphones3D)
            }
        }
    }

    @ViewBuilder
    private var glass: some View {
        GlassPreview(settings: settings, media: player).padding(.top, 11)
        GroupTitle("Pantalla de bloqueo")
        Card {
            ChoiceRow(title: "Estilo del vidrio", selection: $settings.glassStyle, options: GlassStyle.allCases.map { ($0, $0.title) })
            RowDivider()
            tint($settings.lockTint)
            RowDivider()
            SwitchRow(title: "Carátula de vidrio", isOn: $settings.glassArtwork)
        }
        Caption("La carátula se ve como vidrio claro, igual que los iconos claros de macOS.")
        GroupTitle("Isla").padding(.top, -5)
        Card {
            SwitchRow(title: "Isla de vidrio", isOn: $settings.islandGlass)
            RowDivider()
            SwitchRow(title: "Desenfocar el fondo", isOn: $settings.islandBlur)
            if settings.islandGlass {
                RowDivider()
                tint($settings.islandTint)
            }
        }
        Caption("La isla abierta es de vidrio en lugar de negra. El desenfoque suaviza lo que hay detrás.")
    }

    @ViewBuilder
    private var lockScreen: some View {
        Card {
            SwitchRow(title: "Reproductor", isOn: $settings.lockScreenWidgets)
            if settings.lockScreenWidgets {
                RowDivider()
                SwitchRow(title: "Letra palabra por palabra", symbol: "quote.bubble.fill", isOn: $settings.lockLyrics)
                RowDivider()
                SwitchRow(title: "Carátula animada", symbol: "play.square.stack.fill", isOn: $settings.lockMotion)
                RowDivider()
                SwitchRow(title: "Efecto de profundidad", symbol: "square.3.layers.3d.top.filled", isOn: $settings.lockDepth)
            }
        }
        .padding(.top, 11)
        if settings.lockScreenWidgets {
            Caption("Haz clic en la carátula para verla grande. La letra viene de LRCLIB y la carátula animada, de Apple Music. Reciben el título y el artista de la canción.")
        }
        Card {
            SwitchRow(title: "Clima y baterías", isOn: $settings.lockWidgets)
            RowDivider()
            SwitchRow(title: "Concentración", isOn: $settings.lockFocus)
        }
        Card {
            SwitchRow(title: "Mantener la pantalla encendida", isOn: $settings.lockAwake)
            if settings.lockAwake {
                RowDivider()
                MenuRow(title: "Apagar después de", selection: $settings.lockAwakeMinutes,
                        options: [5, 10, 15, 30, 60].map { ($0, "\($0) min") })
            }
        }
        Caption("Sin esta opción, macOS pone el protector de pantalla sobre el bloqueo cuando no lo usas, y tapa la carátula y los widgets.")
        if settings.lockScreenWidgets {
            Card {
                SliderRow(title: "Posición", value: $settings.lockPosition, range: 0...1, step: 0.05,
                          label: abs(settings.lockPosition - Prefs.lockPositionDefault) < 0.01 ? "Normal" : "\(Int((settings.lockPosition * 100).rounded()))%")
                if settings.lockLyrics {
                    RowDivider()
                    SliderRow(title: "Ajuste de la letra", value: $settings.lyricsOffset, range: -2000...2000, step: 100,
                              label: "\(Int(settings.lyricsOffset)) ms")
                }
            }
        }
        Caption("Experimental: usa una API privada de macOS.")
        GroupTitle("Isla")
        Card { SwitchRow(title: "Mostrar la isla con la Mac bloqueada", isOn: $settings.lockIsland) }
        GroupTitle("Sonidos")
        Card {
            SwitchRow(title: "Al bloquear", isOn: $settings.lockSound)
            RowDivider()
            SwitchRow(title: "Al desbloquear", isOn: $settings.unlockSound)
            RowDivider()
            SliderRow(title: "Volumen", value: $settings.soundVolume, range: 0...1, step: 0.05,
                      label: "\(Int((settings.soundVolume * 100).rounded()))%")
        }
    }

    // MARK: Piezas

    /// De claro a tenido, como la barra de vidrio de macOS.
    private func tint(_ value: Binding<Double>) -> some View {
        SliderRow(title: "Tinte", value: value, range: 0...1, step: 0.05, label: "\(Int((value.wrappedValue * 100).rounded()))%")
    }

    private func seconds(_ title: String, _ value: Binding<Double>) -> some View {
        SliderRow(title: title, value: value, range: 1...10, step: 1, label: "\(Int(value.wrappedValue)) s")
    }

    private func source(_ source: MusicSource, _ title: String, bundle: String?) -> some View {
        Button { settings.musicSource = source } label: {
            VStack(spacing: 7) {
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                if let bundle = bundle, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 42, height: 42)
                } else {
                    Image(systemName: bundle == nil ? "person.and.background.dotted" : "music.note").font(.system(size: 24)).frame(width: 42, height: 42)
                }
                Circle().fill(.white).frame(width: 4, height: 4).opacity(settings.musicSource == source ? 1 : 0)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(settings.musicSource == source ? .isSelected : [])
    }

    private func battery(_ style: BatteryStyle, _ title: String) -> some View {
        let chosen = settings.batteryStyle == style
        return Button { settings.batteryStyle = style } label: {
            VStack(spacing: 9) {
                HStack(spacing: 5) {
                    Text("85%").font(.system(size: 14, weight: .medium)).foregroundStyle(BatteryIcon.green)
                    BatteryIcon(level: 0.85, style: style)
                }
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(.black, in: Capsule())
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(chosen ? 0.95 : 0.6))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 92)
            .background(.white.opacity(chosen ? 0.12 : 0.04), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(.white.opacity(chosen ? 0.35 : 0.07), lineWidth: chosen ? 1 : 0.5) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    /// Muestra el aviso de conexion tal como se ve en la isla, con el modelo 3D girando o el icono plano.
    private func headphones(_ animated: Bool, _ title: String) -> some View {
        let chosen = settings.headphones3D == animated
        return Button { settings.headphones3D = animated } label: {
            VStack(spacing: 9) {
                HStack(spacing: 8) {
                    if animated {
                        SpinningHeadphones(model: .proBuds, size: 30).frame(width: 26, height: 26)
                    } else {
                        Image(systemName: HeadphoneModel.proBuds.rawValue).font(.system(size: 16, weight: .medium)).frame(width: 26)
                    }
                    Text("AirPods Pro").font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(.black, in: Capsule())
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(chosen ? 0.95 : 0.6))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 92)
            .background(.white.opacity(chosen ? 0.12 : 0.04), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(.white.opacity(chosen ? 0.35 : 0.07), lineWidth: chosen ? 1 : 0.5) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), icono de los audífonos")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func left(_ button: LeftButton, _ symbol: String, _ label: String) -> some View {
        Button { settings.leftButton = button } label: {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white.opacity(settings.leftButton == button ? 1 : 0.8))
                .frame(width: 60, height: 60)
                .background(settings.leftButton == button ? SettingsStyle.chosen : .white.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.5) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Esquina del reproductor con el boton elegido.
    private var preview: some View {
        let symbols: [LeftButton: String] = [.favorite: "star.fill", .shuffle: "shuffle", .repeating: "repeat"]
        return Scene()
            .overlay(alignment: .topTrailing) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 6) {
                        Text("0:13").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                        Capsule().fill(.white.opacity(0.25)).frame(height: 5)
                    }
                    HStack {
                        Image(systemName: symbols[settings.leftButton] ?? "star.fill")
                            .foregroundStyle(.white.opacity(0.5)).opacity(settings.leftButton == .none ? 0 : 1)
                        Spacer()
                        Image(systemName: "backward.fill")
                    }
                    .font(.system(size: 18, weight: .semibold))
                }
                .padding(.leading, 20).padding(.trailing, 14).padding(.top, 26)
                .frame(width: 138, height: 106, alignment: .top)
                .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 32, style: .continuous))
            }
            .frame(height: 130)
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
    }

    private static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

    /// Foto de la cuenta de macOS.
    private static let avatar: NSImage = {
        let user = CBIdentity(name: NSUserName(), authority: .local()) as? CBUserIdentity
        return user?.image ?? NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: nil) ?? NSImage()
    }()

    private func confirmReset() {
        let alert = NSAlert()
        alert.messageText = "¿Restablecer todos los ajustes?"
        alert.informativeText = "Todos los ajustes vuelven a su valor inicial."
        alert.addButton(withTitle: "Restablecer").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancelar")
        if alert.runModal() == .alertFirstButtonReturn { settings.reset() }
    }
}

/// La tarjeta de bloqueo sobre el fondo de pantalla, con el vidrio elegido.
private struct GlassPreview: View {
    @ObservedObject var settings: Prefs
    @ObservedObject var media: NowPlaying

    /// Se vuelve a leer solo si cambio el fondo de pantalla.
    private static var loaded: (url: URL, image: NSImage?)?
    private static var wallpaper: NSImage? {
        guard let url = NSScreen.screens.first.flatMap({ NSWorkspace.shared.desktopImageURL(for: $0) }) else { return nil }
        if loaded?.url != url { loaded = (url, NSImage(contentsOf: url)) }
        return loaded?.image
    }

    /// Para cuando no suena nada.
    private static let sample: NowPlaying = {
        let media = NowPlaying()
        media.track = Track(app: "Music", title: "Canción", artist: "Artista", duration: 200, position: 70, playing: false,
                            shuffle: false, repeating: false, artworkURL: "", fetchedAt: Date())
        return media
    }()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        background
            .frame(height: 240)
            .overlay {
                LockCard(media: media.track == nil ? Self.sample : media, settings: settings)
                    .scaleEffect(0.5)
                    .frame(width: LockCard.size.width / 2, height: LockCard.size.height / 2)
                    .offset(y: -30)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 7) {
                    Text("Escribe la contraseña").font(.system(size: 7.5, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                        .frame(width: 96, height: 15, alignment: .leading)
                        .padding(.leading, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                    Text("Touch ID o contraseña").font(.system(size: 7.5, weight: .semibold))
                }
                .padding(.bottom, 20)
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.black.opacity(0.35)) }
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var background: some View {
        if let wallpaper = Self.wallpaper {
            Color.clear.overlay { Image(nsImage: wallpaper).resizable().aspectRatio(contentMode: .fill) }.clipped()
        } else {
            Scene()
        }
    }
}

/// Muestra lo que hace la isla con un asistente: trabaja, y despues termina.
private struct AssistantPreview: View {
    @ObservedObject var settings: Prefs

    private static let start = Date(timeIntervalSinceReferenceDate: 0)
    private var samples: [AssistantTurn] {
        let end = settings.assistantDone ? Self.start.addingTimeInterval(48) : nil
        let turns = [AssistantTurn(id: "a", kind: .code, start: Self.start, tokens: 1300),
                     AssistantTurn(id: "b", kind: .code, start: Self.start, tokens: 1300, waiting: true),
                     AssistantTurn(id: "c", kind: .desktop, start: Self.start, tokens: 2600),
                     AssistantTurn(id: "d", kind: .desktop, start: Self.start, tokens: 2600, end: end),
                     AssistantTurn(id: "e", kind: .codex, start: Self.start, tokens: 842),
                     AssistantTurn(id: "f", kind: .grok, start: Self.start, tokens: 1900)]
        return turns.filter {
            switch $0.kind {
            case .code: return settings.claudeActivity
            case .desktop: return settings.desktopActivity
            case .codex: return settings.codexActivity
            case .grok: return settings.grokActivity
            }
        }
    }

    var body: some View {
        let on = settings.assistants && !samples.isEmpty
        NotchShape(top: 8, bottom: 12).fill(.black).frame(width: on ? 266 : 166, height: 34)
            .overlay {
                if on {
                    TimelineView(.periodic(from: .now, by: 3)) { context in
                        let index = Int(context.date.timeIntervalSinceReferenceDate / 3) % samples.count
                        ZStack {
                            AssistantView(turn: samples[index], icon: settings.icon(samples[index].kind),
                                          showsTokens: settings.assistantTokens, showsWaiting: settings.assistantWaiting)
                                .id(index)
                                .transition(.blurReplace)
                        }
                        .animation(.smooth(duration: 0.45), value: index)
                    }
                    .padding(.horizontal, 10)
                    .transition(.blurReplace)
                }
            }
            .animation(IslandView.notice, value: on)
    }
}
