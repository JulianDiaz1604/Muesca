import SwiftUI

/// Averigua si la cancion es explicita. Las apps no lo informan, asi que se busca en el catalogo de Apple.
@MainActor
final class ExplicitCheck: ObservableObject {
    static let shared = ExplicitCheck()
    @Published private(set) var known: [String: Bool] = [:]

    func load(_ track: Track) async {
        guard known[track.id] == nil, !track.artist.isEmpty, track.duration > 0 else { return }
        // Un fallo de red no se guarda, asi se vuelve a intentar.
        guard let songs = try? await MotionSearch.songs(for: track, .shared) else { return }
        if known.count > 500 { known = [:] }
        known[track.id] = MotionSearch.isExplicit(track.title, artist: track.artist, duration: track.duration, in: songs)
    }
}

/// Etiqueta junto al titulo. La busqueda corre solo mientras el reproductor esta a la vista.
struct ExplicitBadge: View {
    let track: Track
    let tint: Color
    @ObservedObject var check = ExplicitCheck.shared

    var body: some View {
        HStack(spacing: 0) {
            if check.known[track.id] == true {
                Image(systemName: "e.square.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
                    .padding(.leading, 5)
                    .accessibilityLabel("Explícita")
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: check.known[track.id])
        .task(id: track.id) { await check.load(track) }
    }
}
