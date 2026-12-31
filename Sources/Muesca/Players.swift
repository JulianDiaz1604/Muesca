import AppKit

/// Apps cuya reproduccion puede mostrar la isla, para elegirlas en Ajustes.
enum Players {
    /// Ademas de Music, Spotify y los navegadores.
    private static let others = ["com.apple.TV", "com.apple.podcasts", "com.apple.QuickTimePlayerX", "org.videolan.vlc", "com.colliderli.iina", "com.tidal.desktop", "com.deezer.deezer-desktop"]
    private static let key = "seenPlayers"

    /// Las que sonaron alguna vez y no estaban en la lista.
    static var seen: [String] { Prefs.store.stringArray(forKey: key) ?? [] }

    static func note(_ bundle: String) {
        guard !bundle.isEmpty, owner(of: bundle, in: known + seen) == nil else { return }
        Prefs.store.set(seen + [bundle], forKey: key)
    }

    private static var known: [String] { NowPlaying.players.values.sorted() + NowPlaying.browsers.sorted() + others }

    /// Las instaladas, con las de musica primero.
    static func list(installed: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }) -> [String] {
        (known + seen).filter(installed)
    }

    /// La app de esa lista a la que pertenece un proceso: los navegadores suenan desde ayudantes.
    static func owner(of bundle: String, in list: [String]) -> String? {
        list.first { AudioProcess.belongs(bundle, to: $0) }
    }

    /// Falso si esa app esta apagada en Ajustes.
    static func shows(_ track: Track, hidden: [String]) -> Bool {
        owner(of: NowPlaying.players[track.app] ?? track.app, in: hidden) == nil
    }
}
