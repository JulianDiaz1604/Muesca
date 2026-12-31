import SwiftUI

/// Medidas y colores de la ventana de Ajustes.
enum SettingsStyle {
    static let blue = Color(red: 0.07, green: 0.49, blue: 1)
    static let size = CGSize(width: 642, height: 780)
    static let sidebar: CGFloat = 240
    static let chosen = Color(red: 0.28, green: 0.45, blue: 0.6)
}

/// Interruptor en capsula, con perilla ancha.
struct CapsuleToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { CapsuleToggleBody(configuration: configuration) }
}

private struct CapsuleToggleBody: View {
    let configuration: ToggleStyleConfiguration
    /// Con la ventana en segundo plano el azul se apaga un poco, pero sigue viendose encendido.
    @Environment(\.controlActiveState) private var window

    private var active: Bool { configuration.isOn }
    private var knob: Color { active ? Color(red: 0.88, green: 0.92, blue: 1) : .white.opacity(0.9) }

    var body: some View {
        HStack(spacing: 12) {
            configuration.label
            Spacer(minLength: 12)
            Button { configuration.isOn.toggle() } label: {
                Capsule()
                    .fill(active ? SettingsStyle.blue.opacity(window == .inactive ? 0.6 : 1) : .white.opacity(0.09))
                    .frame(width: 54, height: 24)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Capsule().fill(knob).frame(width: 32, height: 20).padding(2)
                    }
            }
            .buttonStyle(.plain)
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: configuration.isOn)
        }
    }
}

/// Tarjeta que agrupa filas, con una linea entre ellas.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.vertical, 3)
            .padding(.horizontal, 20)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.07), lineWidth: 0.5) }
    }
}

struct RowDivider: View {
    var body: some View { Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5) }
}

struct RowLabel: View {
    let title: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 10) {
            if let symbol = symbol { Image(systemName: symbol).font(.system(size: 14)).frame(width: 20) }
            Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.92))
        }
    }
}

/// Etiqueta de las funciones en prueba.
struct BetaBadge: View {
    var body: some View {
        Text("BETA")
            .font(.system(size: 9, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.purple.opacity(0.45), in: Capsule())
    }
}

struct SwitchRow: View {
    let title: String
    var symbol: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) { RowLabel(title: title, symbol: symbol) }
            .toggleStyle(CapsuleToggle())
            .frame(height: 52)
    }
}

/// Fila con un icono sobre fondo negro y una aclaracion debajo del titulo.
struct TileRow<Tile: View>: View {
    let title: String
    let detail: String
    var connected = false
    @Binding var isOn: Bool
    @ViewBuilder let tile: Tile

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                tile
                    .frame(width: 34, height: 34)
                    .background(.black, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.92))
                    HStack(spacing: 5) {
                        if connected { Circle().fill(Color(red: 0.2, green: 0.82, blue: 0.35)).frame(width: 6, height: 6) }
                        Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                }
            }
        }
        .toggleStyle(CapsuleToggle())
        .frame(height: 52)
        .padding(.leading, -8)
        .padding(.trailing, -6)
    }
}

/// Elige el dibujo de un asistente, con una muestra de cada uno.
struct IconRow: View {
    let title: String
    @Binding var selection: AssistantIconStyle

    var body: some View {
        HStack(spacing: 8) {
            RowLabel(title: title)
            Spacer()
            ForEach(AssistantIconStyle.choices, id: \.self) { style in
                let chosen = style == selection
                Button { selection = style } label: {
                    // Solo se mueve el elegido.
                    AssistantIcon(style: style, mood: chosen ? .working : .still)
                        .scaleEffect(0.85)
                        .frame(width: 38, height: 34)
                        .background(.black, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(chosen ? SettingsStyle.blue : .white.opacity(0.1), lineWidth: chosen ? 2 : 0.5)
                        }
                }
                .buttonStyle(.plain)
                .help(style.title)
                .accessibilityLabel(style.title)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(.trailing, -6)
        .frame(height: 52)
    }
}

/// Barra con perilla en capsula y el valor a la derecha.
struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let label: String

    var body: some View {
        HStack(spacing: 14) {
            RowLabel(title: title)
            Spacer(minLength: 0)
            GeometryReader { geo in
                let travel = geo.size.width - 21
                let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14)).frame(height: 6)
                    Capsule().fill(.white).frame(width: 10 + travel * fraction, height: 6)
                    Capsule().fill(.white).frame(width: 21, height: 17)
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                        .offset(x: travel * fraction)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let part = min(max((drag.location.x - 10.5) / max(travel, 1), 0), 1)
                    let raw = range.lowerBound + part * (range.upperBound - range.lowerBound)
                    let new = min(max((raw / step).rounded() * step, range.lowerBound), range.upperBound)
                    if new != value { value = new }
                })
            }
            .frame(width: 98)
            .accessibilityRepresentation { Slider(value: $value, in: range, step: step) { Text(title) } }
            Text(label)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 6)
                .frame(width: 70, height: 25)
                .background(.white.opacity(0.13), in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.14)) }
        }
        .frame(height: 52)
    }
}

/// Opcion elegida con una flecha, que abre un menu.
struct MenuRow<Value: Hashable>: View {
    let title: String
    var symbol: String?
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        HStack {
            RowLabel(title: title, symbol: symbol)
            Spacer()
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 5) {
                    Text(options.first { $0.0 == selection }?.1 ?? "").font(.system(size: 14, weight: .medium))
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .frame(height: 52)
    }
}

struct SegmentRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        HStack {
            RowLabel(title: title)
            Spacer()
            HStack(spacing: 0) {
                ForEach(options, id: \.0) { option in
                    let chosen = option.0 == selection
                    Button { selection = option.0 } label: {
                        Text(option.1)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(chosen ? .white : .white.opacity(0.5))
                            .padding(.horizontal, 12)
                            .frame(height: 25)
                            .background(.white.opacity(chosen ? 0.16 : 0), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(.white.opacity(0.08), in: Capsule())
            .animation(.easeOut(duration: 0.2), value: selection)
        }
        .frame(height: 52)
    }
}

/// Opciones en botones anchos, debajo del titulo.
struct ChoiceRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            RowLabel(title: title)
            HStack(spacing: 12) {
                ForEach(options, id: \.0) { option in
                    let chosen = option.0 == selection
                    Button { selection = option.0 } label: {
                        Text(option.1)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(chosen ? 1 : 0.6))
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(chosen ? SettingsStyle.chosen : .white.opacity(0.09),
                                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.5) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .padding(.horizontal, -5)
            .animation(.easeOut(duration: 0.2), value: selection)
        }
        .padding(.top, 13)
        .padding(.bottom, 14)
    }
}

/// Fondo desenfocado para las vistas previas. Es un dibujo propio, no una foto.
struct Scene: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                LinearGradient(colors: [Color(red: 0.42, green: 0.46, blue: 0.53), Color(red: 0.36, green: 0.33, blue: 0.32)],
                               startPoint: .top, endPoint: .bottom)
                blob(Color(red: 0.24, green: 0.32, blue: 0.43), w * 0.5, h * 0.5).position(x: w * 0.3, y: h * 0.45)
                blob(Color(red: 0.72, green: 0.63, blue: 0.52), w * 0.4, h * 0.3).position(x: w * 0.4, y: 0)
                blob(Color(red: 0.23, green: 0.18, blue: 0.14), w * 0.3, h * 0.6).position(x: w * 0.05, y: h * 0.9)
                blob(Color(red: 0.48, green: 0.31, blue: 0.23), w * 0.1, h * 0.7).position(x: w * 0.63, y: h * 0.55)
                blob(Color(red: 0.36, green: 0.28, blue: 0.16), w * 0.25, h * 0.5).position(x: w, y: h * 0.8)
            }
            .blur(radius: 14)
        }
        .background(Color(red: 0.38, green: 0.38, blue: 0.4))
        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(.black.opacity(0.35)) }
    }

    private func blob(_ color: Color, _ width: CGFloat, _ height: CGFloat) -> some View {
        Ellipse().fill(color).frame(width: width, height: height)
    }
}

/// Titulo pequeno sobre una tarjeta.
struct GroupTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 20)
            .padding(.top, 7)
            .padding(.bottom, -8)
    }
}

/// Aclaracion centrada debajo de una tarjeta.
struct Caption: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.4))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 22)
            .padding(.top, -8)
    }
}
