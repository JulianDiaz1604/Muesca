import AppKit
import Combine

/// Una isla por cada pantalla elegida en Ajustes.
final class IslandGroup {
    private let model: IslandModel
    /// Espacio comun a todas las islas, por encima de los escritorios.
    private let space = FixedSpace(level: Int32.max)
    /// Recibe los avisos del sistema. Siempre esta, en la primera pantalla elegida.
    private lazy var first = IslandController(model: model, space: space) { [weak self] in
        self?.chosen.first.flatMap(NSScreen.with(id:))
    }
    /// Las demas pantallas, por identificador. Repiten los avisos de la primera.
    private var others: [CGDirectDisplayID: IslandController] = [:]
    private var bag = Set<AnyCancellable>()

    init(model: IslandModel) {
        self.model = model
    }

    private var chosen: [CGDirectDisplayID] {
        model.settings.displayChoice.pick(from: NSScreen.screens.map { ($0.displayID, $0.notch != nil) })
    }

    func start() {
        first.start()
        update()
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .map { _ in }
            .merge(with: model.settings.$displayChoice.dropFirst().removeDuplicates().map { _ in })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.update() }
            .store(in: &bag)
    }

    /// Acomoda las islas a las pantallas conectadas.
    private func update() {
        let chosen = self.chosen
        guard !chosen.isEmpty else { return }
        first.place()
        let rest = Set(chosen.dropFirst())
        for (id, island) in others where !rest.contains(id) {
            island.stop()
            others[id] = nil
        }
        for id in rest {
            if let island = others[id] { island.place(); continue }
            let island = IslandController(model: IslandModel(mirroring: model), space: space) { NSScreen.with(id: id) }
            others[id] = island
            island.start()
        }
        Log.app.notice("isla: en \(chosen.count) pantallas")
    }
}

extension DisplayChoice {
    /// Pantallas con isla. La primera de la lista es la que recibe los avisos.
    /// `screens` viene en el orden del sistema: la principal va primero.
    func pick(from screens: [(id: CGDirectDisplayID, notch: Bool)]) -> [CGDirectDisplayID] {
        guard let main = screens.first?.id else { return [] }
        let builtIn = screens.first { $0.notch }?.id ?? main
        switch self {
        case .main: return [main]
        case .builtIn: return [builtIn]
        case .all: return [builtIn] + screens.map(\.id).filter { $0 != builtIn }
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    }

    static func with(id: CGDirectDisplayID) -> NSScreen? { screens.first { $0.displayID == id } }

    /// Tamano de la muesca, o nulo si la pantalla no tiene.
    var notch: CGSize? {
        guard safeAreaInsets.top > 0, let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea else { return nil }
        return CGSize(width: frame.width - left.width - right.width + 4, height: safeAreaInsets.top)
    }
}
