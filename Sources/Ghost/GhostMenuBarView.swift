import AppKit
import SwiftUI

/// Icono de estado (barra de menú y cabecera del popover): un fantasma dibujado a partir de
/// la silueta de `Assets/AppIcon.svg`. Es una imagen *template*, así que macOS la colorea
/// solo según el modo claro/oscuro y el estado del botón.
///
/// - Inactivo: contorno con ojos abiertos (el botón además aparece atenuado).
/// - Mac despierto: fantasma relleno con ojos abiertos.
/// - Modo Sonámbulo: relleno con ojos abiertos y una "z" (dormido, pero con la pantalla viva).
/// - Modo Ghost: fantasma relleno con los ojos cerrados (pantalla apagada, Mac vivo).
/// - Pausa por batería baja: SF Symbol `battery.25percent`.
enum GhostIcon {
    enum State { case idle, awake, sleepwalker, ghost, lockout }

    static func state(isAwake: Bool, ghostMode: Bool, lockout: Bool, sleepwalker: Bool = false) -> State {
        if lockout { return .lockout }
        if ghostMode { return .ghost }
        if sleepwalker, isAwake { return .sleepwalker }
        if isAwake { return .awake }
        return .idle
    }

    /// Imagen template de 18×18 pt.
    static func image(for state: State) -> NSImage {
        if state == .lockout {
            let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
            let image = NSImage(systemSymbolName: "battery.25percent", accessibilityDescription: "Ghost")?
                .withSymbolConfiguration(configuration) ?? NSImage()
            image.isTemplate = true
            return image
        }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            drawGhost(state)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Ghost"
        return image
    }

    // MARK: Dibujo

    /// Escala la silueta del SVG (x 322…702, y 296…792) a 16 pt de alto, centrada en 18×18.
    private static let scale: CGFloat = 16 / 496
    private static let originX: CGFloat = (18 - 380 * scale) / 2

    /// `dx` desplaza el fantasma (en Sonámbulo se corre a la izquierda para dejar sitio a la "z").
    private static func point(_ x: CGFloat, _ y: CGFloat, dx: CGFloat) -> NSPoint {
        NSPoint(x: originX + dx + (x - 322) * scale, y: 1 + (y - 296) * scale)
    }

    private static func bodyPath(dx: CGFloat) -> NSBezierPath {
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { point(x, y, dx: dx) }
        let path = NSBezierPath()
        path.move(to: p(322, 528))
        path.curve(to: p(512, 296), controlPoint1: p(322, 398), controlPoint2: p(406, 296))
        path.curve(to: p(702, 528), controlPoint1: p(618, 296), controlPoint2: p(702, 398))
        path.line(to: p(702, 748))
        // Tres ondas en la base (medias elipses rx 63.33, ry 44), de derecha a izquierda.
        let rx: CGFloat = 63.33, ry: CGFloat = 44, top: CGFloat = 748, k: CGFloat = 0.5523
        for cx in [638.67, 512, 385.33] as [CGFloat] {
            path.curve(to: p(cx, top + ry),
                       controlPoint1: p(cx + rx, top + k * ry),
                       controlPoint2: p(cx + k * rx, top + ry))
            path.curve(to: p(cx - rx, top),
                       controlPoint1: p(cx - k * rx, top + ry),
                       controlPoint2: p(cx - rx, top + k * ry))
        }
        path.close()
        return path
    }

    private static func eyeCenters(dx: CGFloat) -> [NSPoint] {
        [point(450, 515, dx: dx), point(574, 515, dx: dx)]
    }

    private static func openEyes(dx: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        for center in eyeCenters(dx: dx) {
            path.appendOval(in: NSRect(x: center.x - 1, y: center.y - 1.35, width: 2, height: 2.7))
        }
        return path
    }

    /// Ojos cerrados "‿ ‿" como en el icono de la app.
    private static func closedEyes(dx: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        for center in eyeCenters(dx: dx) {
            let half: CGFloat = 1.35, dip: CGFloat = 1.2
            let start = NSPoint(x: center.x - half, y: center.y - dip / 2)
            let end = NSPoint(x: center.x + half, y: center.y - dip / 2)
            let control = NSPoint(x: center.x, y: center.y - dip / 2 + dip * 2)
            path.move(to: start)
            path.curve(to: end,
                       controlPoint1: NSPoint(x: start.x + (control.x - start.x) * 2 / 3,
                                              y: start.y + (control.y - start.y) * 2 / 3),
                       controlPoint2: NSPoint(x: end.x + (control.x - end.x) * 2 / 3,
                                              y: end.y + (control.y - end.y) * 2 / 3))
        }
        path.lineWidth = 1.3
        path.lineCapStyle = .round
        return path
    }

    /// "z" pequeña arriba a la derecha (Modo Sonámbulo).
    private static func sleepyZ() -> NSBezierPath {
        let path = NSBezierPath()
        let left: CGFloat = 13.6, right: CGFloat = 17.2, top: CGFloat = 0.9, bottom: CGFloat = 4.5
        path.move(to: NSPoint(x: left, y: top))
        path.line(to: NSPoint(x: right, y: top))
        path.line(to: NSPoint(x: left, y: bottom))
        path.line(to: NSPoint(x: right, y: bottom))
        path.lineWidth = 1.2
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        return path
    }

    private static func drawGhost(_ state: State) {
        NSColor.black.set()
        let dx: CGFloat = state == .sleepwalker ? -1.6 : 0
        let body = bodyPath(dx: dx)
        switch state {
        case .idle:
            body.lineWidth = 1.3
            body.lineJoinStyle = .round
            body.stroke()
            openEyes(dx: dx).fill()
        case .awake, .sleepwalker, .ghost:
            body.fill()
            // Los ojos se recortan del relleno para que se vea el fondo de la barra.
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            if state == .ghost { closedEyes(dx: dx).stroke() } else { openEyes(dx: dx).fill() }
            if state == .sleepwalker {
                // Margen transparente alrededor de la "z" para separarla de la cabeza.
                let gap = sleepyZ()
                gap.lineWidth = 3
                gap.stroke()
            }
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            if state == .sleepwalker { sleepyZ().stroke() }
        case .lockout:
            break
        }
    }
}

/// Qué página muestra el panel de la barra de menú. Los ajustes viven dentro del mismo
/// panel (con «‹ Volver») en lugar de en una ventana aparte que podía quedar escondida.
@MainActor
final class PanelRouter: ObservableObject {
    enum Page { case main, settings }
    @Published var page: Page = .main
}

@MainActor
struct GhostMenuBarView: View {
    @ObservedObject var controller: GhostController
    @ObservedObject var settings: GhostSettings
    @ObservedObject var router: PanelRouter
    @ObservedObject private var stats = GhostStats.shared
    let quit: () -> Void

    @State private var showingUntilPicker = false
    @State private var untilDate = Date().addingTimeInterval(3600)

    private let cardFill = Color.primary.opacity(0.06)

    var body: some View {
        Group {
            switch router.page {
            case .main: mainPage
            case .settings: settingsPage
            }
        }
        .animation(.easeInOut(duration: 0.15), value: router.page)
    }

    // MARK: Página principal

    private var mainPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            modeCard
            ghostModeButton
            timerSection
            if !controller.triggerReasons.isEmpty {
                triggerChips
            }
            if let notice = controller.notice {
                noticeView(notice)
            }
            statsRow
            if stats.awakeSeconds >= 60 {
                Text(todaySummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            Divider().opacity(0.4)
            footer
        }
        .padding(16)
        .frame(width: 330)
    }

    // MARK: Página de ajustes

    private var settingsPage: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    router.page = .main
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                        Text("Volver")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .keyboardShortcut(.cancelAction)
                Spacer()
                Text("Ajustes").font(.headline)
                Spacer()
                // Equilibra el título al centro.
                Text("‹ Volver").opacity(0).accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            GhostSettingsView(settings: settings, controller: controller)
        }
        .frame(width: 420, height: 580)
    }

    // MARK: Cabecera

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(controller.isAwake ? Color.primary.opacity(0.16) : cardFill)
                    .frame(width: 40, height: 40)
                Image(nsImage: GhostIcon.image(for: GhostIcon.state(isAwake: controller.isAwake,
                                                                    ghostMode: controller.ghostModeActive,
                                                                    lockout: controller.batteryLockout,
                                                                    sleepwalker: controller.sleepwalkerActive)))
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 22, height: 22)
                    .foregroundStyle(.primary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Ghost")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Text(controller.statusLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let end = controller.sessionEndsAt {
                Text(end, style: .timer)
                    .font(.system(.callout, design: .monospaced).weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.primary.opacity(0.85))
            }
        }
    }

    // MARK: Modo (despierto / sonámbulo) y tapa cerrada

    private var modeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: controller.sleepwalkerActive ? "figure.walk" : "cup.and.saucer.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(controller.isAwake ? .primary : .secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mantener Mac despierto")
                        .font(.system(size: 13, weight: .medium))
                    Text(awakeSubtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Toggle("", isOn: Binding(
                    get: { controller.isAwake },
                    set: { $0 ? controller.setAwakeOnly(true) : controller.turnOff() }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .disabled(controller.batteryLockout)
            }

            Picker("Modo", selection: Binding(
                get: { controller.sleepwalkerActive },
                set: { $0 ? controller.setSleepwalker(true) : controller.setAwakeOnly(true) }
            )) {
                Label("Normal", systemImage: "cup.and.saucer.fill").tag(false)
                Label("Sonámbulo", systemImage: "figure.walk").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .disabled(controller.batteryLockout)
            .help("Normal: la pantalla se apaga como siempre. Sonámbulo: la pantalla tampoco se apaga.")

            Divider().opacity(0.5)

            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(controller.lidModeActive ? .primary : .secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text("También con la tapa cerrada")
                        .font(.system(size: 12, weight: .medium))
                    Text(controller.lidAuthorizing
                         ? "Esperando tu contraseña (solo la primera vez)…"
                         : "Sobre una mesa, no en una mochila")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if controller.lidAuthorizing {
                    ProgressView().controlSize(.small)
                } else {
                    Toggle("", isOn: Binding(
                        get: { controller.lidModeActive },
                        set: { controller.setLidMode($0) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.mini)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardFill))
    }

    private var awakeSubtitle: String {
        if controller.batteryLockout { return "En pausa por batería baja" }
        if controller.isAwake && !controller.manualAwake && !controller.triggerReasons.isEmpty {
            return "Automático por " + controller.triggerReasons.joined(separator: ", ")
        }
        if !controller.isAwake { return "Apagado · el Mac duerme con normalidad" }
        return controller.sleepwalkerActive
            ? "La pantalla tampoco se apaga"
            : "La pantalla se apaga como siempre"
    }

    // MARK: Modo Ghost

    private var ghostModeButton: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: { controller.toggleGhostMode() }) {
                HStack(spacing: 10) {
                    Image(systemName: controller.ghostModeActive ? "sun.max.fill" : "moon.stars.fill")
                        .font(.system(size: 14, weight: .semibold))
                    Text(controller.ghostModeActive ? "Salir del Modo Ghost" : "Activar Modo Ghost")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                    Text(settings.hotkey.display)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.1)))
                }
                .foregroundStyle(.primary)
                .padding(12)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Color.primary.opacity(0.16), Color.primary.opacity(0.07)],
                            startPoint: .top,
                            endPoint: .bottom
                        ))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1))
                )
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(controller.batteryLockout)

            Text(ghostModeCaption)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.leading, 2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var ghostModeCaption: String {
        let what = settings.useBlackCurtain
            ? "Cubre las pantallas con negro; el Mac sigue trabajando."
            : "Apaga la pantalla al instante; el Mac sigue trabajando."
        return controller.isAwake ? what : what + " Al volver, el Mac duerme con normalidad."
    }

    // MARK: Duración

    private var timerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("DURACIÓN")
                    .font(.caption2.weight(.semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
                if let end = controller.sessionEndsAt {
                    Text("hasta las \(end.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button("+15 min") { controller.extend(minutes: 15) }
                        .buttonStyle(.borderless)
                        .font(.caption2.weight(.semibold))
                        .help("Alargar 15 minutos")
                }
            }
            HStack(spacing: 5) {
                ForEach(GhostDuration.presets) { duration in
                    let selected = controller.manualAwake && controller.selectedDuration == duration
                    chip(duration.shortLabel, selected: selected,
                         help: duration.minutes == nil ? "Sin límite" : "Mantener despierto \(duration.shortLabel)") {
                        if !selected { controller.enable(duration) }
                    }
                }
                chip("⋯", selected: controller.manualAwake && !isPresetSelected || showingUntilPicker,
                     help: "Hasta una hora concreta") {
                    if !showingUntilPicker, let end = controller.sessionEndsAt { untilDate = end }
                    showingUntilPicker.toggle()
                }
            }
            if showingUntilPicker {
                HStack(spacing: 8) {
                    Text("Hasta las").font(.caption)
                    DatePicker("", selection: $untilDate, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .fixedSize()
                    Spacer(minLength: 0)
                    Button("Aplicar") {
                        controller.enable(until: untilDate)
                        showingUntilPicker = false
                    }
                    .controlSize(.small)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private var isPresetSelected: Bool {
        guard let selected = controller.selectedDuration else { return false }
        return GhostDuration.presets.contains(selected)
    }

    private func chip(_ label: String, selected: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .foregroundStyle(selected ? Color(nsColor: .windowBackgroundColor) : Color.primary.opacity(0.9))
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(selected ? Color.primary.opacity(0.9) : cardFill)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: Triggers y avisos

    private var triggerChips: some View {
        HStack(spacing: 6) {
            Image(systemName: "bolt.fill")
                .font(.caption2)
                .foregroundStyle(.yellow)
            Text("Despierto por:")
                .font(.caption2)
                .foregroundStyle(.secondary)
            ForEach(controller.triggerReasons, id: \.self) { reason in
                Text(reason)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(cardFill))
            }
            Spacer(minLength: 0)
        }
        .help("Lo que mantiene el Mac despierto ahora: apps vigiladas, agentes de IA trabajando, `ghost run`, CPU o red. Se configuran en Ajustes.")
    }

    private func noticeView(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill").foregroundStyle(.orange)
            Text(text)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                controller.notice = nil
            } label: {
                Image(systemName: "xmark").font(.caption2)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.12)))
    }

    // MARK: Estadísticas en vivo

    private var statsRow: some View {
        HStack(spacing: 0) {
            stat(symbol: "cpu",
                 value: controller.cpuUsage.map { String(format: "%.0f%%", $0) } ?? "—")
            Spacer()
            stat(symbol: "arrow.up.arrow.down",
                 value: controller.networkKBps.map(GhostFormat.rate) ?? "—")
            Spacer()
            stat(symbol: batterySymbol,
                 value: controller.battery.percent.map { "\($0)%" } ?? "AC")
        }
        .padding(.horizontal, 4)
    }

    private var todaySummary: String {
        var text = "Hoy: \(GhostStats.format(stats.awakeSeconds)) despierto"
        if stats.screenOffSeconds >= 60 {
            text += " · \(GhostStats.format(stats.screenOffSeconds)) con la pantalla apagada"
        }
        return text
    }

    private var batterySymbol: String {
        if !controller.battery.hasBattery { return "powerplug.fill" }
        return controller.battery.isOnAC ? "battery.100percent.bolt" : "battery.50percent"
    }

    private func stat(symbol: String, value: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .monospacedDigit()
        }
    }

    // MARK: Pie

    private var footer: some View {
        HStack {
            Button("Ajustes…") { router.page = .settings }
                .keyboardShortcut(",", modifiers: .command)
            Spacer()
            Button("Salir de Ghost", action: quit)
                .keyboardShortcut("q", modifiers: .command)
        }
        .buttonStyle(.plain)
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}
