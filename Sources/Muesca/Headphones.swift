import Foundation

/// Bateria de audifonos Bluetooth, leida de `system_profiler`.
struct HeadphoneBattery: Equatable {
    var left: Int?
    var right: Int?
    var chargingCase: Int?
    var single: Int?

    /// El nivel mas bajo de lo que va en los oidos.
    var lowest: Int? {
        [left, right, single].compactMap { $0 }.min()
    }

    static func parse(_ output: String, device: String) -> HeadphoneBattery? {
        let lines = output.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == device + ":" }) else {
            return nil
        }
        let indent = lines[start].prefix { $0 == " " }.count
        var battery = HeadphoneBattery()
        for line in lines[(start + 1)...] {
            let depth = line.prefix { $0 == " " }.count
            if depth <= indent && !line.trimmingCharacters(in: .whitespaces).isEmpty { break }
            let parts = line.trimmingCharacters(in: .whitespaces).components(separatedBy: ": ")
            guard parts.count == 2,
                  let value = Int(parts[1].replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces))
            else { continue }
            switch parts[0] {
            case "Left Battery Level": battery.left = value
            case "Right Battery Level": battery.right = value
            case "Case Battery Level": battery.chargingCase = value
            case "Battery Level": battery.single = value
            default: break
            }
        }
        return battery == HeadphoneBattery() ? nil : battery
    }

    /// Tarda alrededor de un segundo: no llamar en el hilo principal.
    static func read(device: String) -> HeadphoneBattery? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return parse(String(data: data, encoding: .utf8) ?? "", device: device)
    }
}
