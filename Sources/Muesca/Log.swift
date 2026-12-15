import os

/// Registro de diagnostico. Ver con:
/// log stream --predicate 'subsystem == "local.muesca.app"'
enum Log {
    static let app = Logger(subsystem: "local.muesca.app", category: "app")
}
