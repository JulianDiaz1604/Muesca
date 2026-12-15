import AppKit

/// Espacio propio que queda encima de todos los escritorios. Las ventanas que
/// se agregan no se deslizan al cambiar de escritorio. Usa SkyLight, una API
/// privada de Apple; si falta alguna funcion no hace nada.
final class FixedSpace {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int, CFDictionary?) -> UInt64
    private typealias SpaceSetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias SpacesCall = @convention(c) (Int32, CFArray) -> Int32
    private typealias WindowsCall = @convention(c) (Int32, CFArray, CFArray) -> Void
    private typealias CopySpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)

    private static func symbol<T>(_ name: String) -> T? {
        guard let handle = handle, let ptr = dlsym(handle, name) else { return nil }
        return unsafeBitCast(ptr, to: T.self)
    }

    private let connection: Int32
    private let space: UInt64
    private let add: WindowsCall
    private let remove: WindowsCall

    init?(level: Int32) {
        guard let main: MainConnection = Self.symbol("SLSMainConnectionID"),
              let create: SpaceCreate = Self.symbol("SLSSpaceCreate"),
              let setLevel: SpaceSetLevel = Self.symbol("SLSSpaceSetAbsoluteLevel"),
              let show: SpacesCall = Self.symbol("SLSShowSpaces"),
              let add: WindowsCall = Self.symbol("SLSAddWindowsToSpaces"),
              let remove: WindowsCall = Self.symbol("SLSRemoveWindowsFromSpaces") else {
            Log.app.error("espacio fijo: faltan funciones de SkyLight")
            return nil
        }
        connection = main()
        space = create(connection, 1, nil)
        guard space != 0 else {
            Log.app.error("espacio fijo: no se pudo crear")
            return nil
        }
        _ = setLevel(connection, space, level)
        _ = show(connection, [NSNumber(value: space)] as CFArray)
        self.add = add
        self.remove = remove
    }

    func add(_ window: NSWindow) {
        add(connection, [NSNumber(value: window.windowNumber)] as CFArray, [NSNumber(value: space)] as CFArray)
        // El servidor de ventanas tarda un momento en registrar el cambio.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak window] in
            guard let self = self, let window = window else { return }
            Log.app.notice("espacio fijo \(self.space): ventana en \(self.spaces(of: window), privacy: .public)")
        }
    }

    private func spaces(of window: NSWindow) -> String {
        guard let copy: CopySpaces = Self.symbol("SLSCopySpacesForWindows"),
              let list = copy(connection, 0xFFFF, [NSNumber(value: window.windowNumber)] as CFArray)?.takeRetainedValue() as? [NSNumber]
        else { return "?" }
        return list.map(\.stringValue).joined(separator: ",")
    }

    func remove(_ window: NSWindow) {
        remove(connection, [NSNumber(value: window.windowNumber)] as CFArray, [NSNumber(value: space)] as CFArray)
    }
}
