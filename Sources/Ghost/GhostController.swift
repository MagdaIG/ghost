import AppKit
import Combine

/// Duración de una sesión manual. `minutes == nil` significa indefinida.
struct GhostDuration: Hashable, Identifiable {
    let minutes: Int?

    var id: Int { minutes ?? -1 }

    static let indefinite = GhostDuration(minutes: nil)
    static let presets: [GhostDuration] = [15, 30, 60, 120, 240].map { GhostDuration(minutes: $0) } + [.indefinite]

    var shortLabel: String {
        guard let minutes else { return "∞" }
        if minutes < 60 { return "\(minutes)m" }
        if minutes % 60 == 0 { return "\(minutes / 60)h" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }
}

/// Cerebro de Ghost: combina sesión manual, temporizador, triggers y protección de batería
/// en una única decisión ("¿debe el sistema mantenerse despierto?") y orquesta el Modo Ghost.
@MainActor
final class GhostController: ObservableObject {
    static let shared = GhostController()

    // Dependencias (propiedades calculadas para evitar inicializadores aislados en propiedades).
    var power: GhostPowerManager { .shared }
    var settings: GhostSettings { .shared }
    var curtain: BlackCurtainManager { .shared }
    private var hotkeys: GhostHotkeyManager { .shared }
    private let sampler = SystemLoadSampler()
    private let agentWatcher = AgentWatcher()
    var stats: GhostStats { .shared }

    // Estado publicado para la UI.
    @Published private(set) var isAwake = false
    @Published private(set) var manualAwake = false
    @Published private(set) var selectedDuration: GhostDuration?
    @Published private(set) var sessionEndsAt: Date?
    @Published private(set) var ghostModeActive = false
    @Published private(set) var isDisplayAsleep = false
    @Published private(set) var curtainVisible = false
    @Published private(set) var triggerReasons: [String] = []
    @Published private(set) var cpuUsage: Double?
    @Published private(set) var networkKBps: Double?
    @Published private(set) var battery = BatteryStatus.unknown
    @Published private(set) var batteryLockout = false
    @Published private(set) var hotkeyRegistered = false
    /// Modo tapa cerrada pedido por el usuario (solo actúa mientras el Mac está despierto).
    @Published private(set) var lidModeActive = false
    /// Modo Sonámbulo: además del sistema, mantiene la pantalla encendida.
    @Published private(set) var sleepwalkerActive = false
    /// Mostrando el diálogo de administrador para autorizar el Modo tapa cerrada.
    @Published private(set) var lidAuthorizing = false
    @Published var notice: String?

    /// La UI lo usa para cerrar el popover antes de apagar la pantalla.
    var onRequestClosePopover: (@MainActor () -> Void)?

    static let monitorInterval: TimeInterval = 5
    static let triggerCooldown: TimeInterval = 60
    /// Umbrales automáticos de los triggers de CPU y red (sin ajustes que tocar).
    static let cpuThreshold: Double = 50
    static let networkThresholdKBps: Double = 500
    /// Un agente de IA cuenta como "trabajando" hasta 2 min después de su último pico
    /// (mientras espera la respuesta del modelo apenas usa CPU).
    static let agentCooldown: TimeInterval = 120
    /// Tope de una sesión temporizada (30 días). Más allá, usar "sin límite".
    static let maxSessionMinutes = 30 * 24 * 60

    private var sessionTimer: Timer?
    private var monitorTimer: Timer?
    private var pendingDisplaySleep: Task<Void, Never>?
    private var lastCPUHighAt: Date?
    private var lastNetworkHighAt: Date?
    /// Triggers que el usuario apagó a mano. Siguen ignorándose mientras la causa siga
    /// presente (p. ej. Docker abierto); cuando desaparece, vuelven a funcionar solos.
    private var suppressedTriggers: Set<String> = []
    /// La sesión la abrió el Modo Ghost (el Mac estaba inactivo): al salir del Modo Ghost
    /// se cierra también, para que el Mac no quede despierto sin límite por sorpresa.
    private var sessionStartedByGhostMode = false
    /// Último momento en que cada agente de IA estuvo trabajando.
    private var agentLastBusy: [String: Date] = [:]
    /// Procesos que pidieron mantener el Mac despierto (`ghost run`): pid → nombre.
    private(set) var holds: [pid_t: String] = [:]
    /// Para «Al terminar»: el apagado lo pidió el usuario (entonces no se duerme/bloquea).
    private var offByUser = false
    private var wasAwake = false
    private var whenDoneTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var workspaceObservers: [NSObjectProtocol] = []
    private var statusWriteScheduled = false
    private var lastWrittenStatus = ""
    /// Lo que Ghost aplicó realmente con `pmset disablesleep`.
    private var lidApplied = false
    private var started = false

    private init() {}

    // MARK: - Ciclo de vida

    func start() {
        guard !started else { return }
        started = true

        // Si una ejecución anterior se cerró con la tapa desbloqueada, se restaura ya.
        GhostLidManager.restoreIfLeftOver()

        hotkeys.onPressed = { [weak self] in
            self?.handleHotkey()
        }
        settings.$hotkey
            .removeDuplicates()
            .sink { [weak self] shortcut in
                self?.registerHotkey(shortcut)
            }
            .store(in: &cancellables)

        settings.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor in self?.settingsDidChange() }
            }
            .store(in: &cancellables)

        power.$isDisplayAsleep
            .removeDuplicates()
            .sink { [weak self] asleep in
                self?.displaySleepChanged(asleep)
            }
            .store(in: &cancellables)

        curtain.$isVisible
            .removeDuplicates()
            .sink { [weak self] visible in
                self?.curtainVisibilityChanged(visible)
            }
            .store(in: &cancellables)

        curtain.onDismissRequested = { [weak self] in
            self?.exitGhostMode()
        }

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.evaluateTriggers()
                    self?.reconcile()
                }
            }
            workspaceObservers.append(observer)
        }

        workspaceObservers.append(NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.checkThermal() }
        })

        let timer = Timer(timeInterval: Self.monitorInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        monitorTimer = timer

        tick()
    }

    func shutdown() {
        pendingDisplaySleep?.cancel()
        pendingDisplaySleep = nil
        sessionTimer?.invalidate()
        monitorTimer?.invalidate()
        curtain.hide()
        hotkeys.unregister()
        if lidApplied, GhostLidManager.setSleepDisabled(false) { lidApplied = false }
        power.releaseAll()
        try? FileManager.default.removeItem(at: Self.statusFileURL)
    }

    // MARK: - Sesión manual y temporizador

    func enable(_ duration: GhostDuration) {
        sessionStartedByGhostMode = false
        suppressedTriggers = []
        refreshBattery()
        if batteryLockout {
            notice = "Batería por debajo de \(settings.batteryThreshold)% sin cargador: Ghost está en pausa para protegerla."
            reconcile()
            return
        }

        manualAwake = true
        selectedDuration = duration
        sessionTimer?.invalidate()
        sessionTimer = nil

        if let minutes = duration.minutes {
            let end = Date().addingTimeInterval(TimeInterval(minutes * 60))
            sessionEndsAt = end
            let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.sessionExpired() }
            }
            RunLoop.main.add(timer, forMode: .common)
            sessionTimer = timer
        } else {
            sessionEndsAt = nil
        }

        notice = nil
        reconcile()
    }

    func disable() {
        manualAwake = false
        sleepwalkerActive = false
        selectedDuration = nil
        sessionEndsAt = nil
        sessionTimer?.invalidate()
        sessionTimer = nil
        reconcile()
    }

    // MARK: - Modo del selector: Apagado · Despierto · Sonámbulo

    enum Mode: Hashable { case off, awake, sleepwalker }

    /// Lo que eligió el usuario en el selector. La tapa cerrada y los triggers van aparte.
    var mode: Mode {
        guard manualAwake else { return .off }
        return sleepwalkerActive ? .sleepwalker : .awake
    }

    func setMode(_ newMode: Mode) {
        switch newMode {
        case .off:
            guard manualAwake else { return }
            stopManual()
        case .awake:
            if sleepwalkerActive {
                sleepwalkerActive = false
                reconcile()
            } else if !manualAwake {
                enable(.indefinite)
            }
        case .sleepwalker:
            if !manualAwake { enable(.indefinite) }
            guard manualAwake else { return }
            sleepwalkerActive = true
            reconcile()
        }
    }

    /// Cierra la sesión manual (lo que eligió el usuario en el selector).
    private func stopManual() {
        whenDoneTask?.cancel()
        whenDoneTask = nil
        if ghostModeActive { exitGhostMode() }
        sessionStartedByGhostMode = false
        offByUser = true
        disable()
    }

    /// Ignora los triggers activos ahora mismo (apps, IA, CPU, red) hasta que terminen.
    func ignoreTriggers() {
        suppressedTriggers.formUnion(triggerReasons)
        triggerReasons = []
        offByUser = true
        reconcile()
    }

    /// Apagar todo (clic derecho, `ghost off`): sesión, tapa cerrada y triggers activos.
    func turnOff() {
        lidModeActive = false
        suppressedTriggers.formUnion(triggerReasons)
        triggerReasons = []
        stopManual()
    }

    func toggleAwake() {
        isAwake ? turnOff() : enable(.indefinite)
    }

    /// Alarga la sesión temporizada (o la convierte en temporizada si no tenía límite).
    func extend(minutes: Int) {
        guard minutes > 0 else { return }
        let base = max(sessionEndsAt ?? Date(), Date())
        enable(until: base.addingTimeInterval(TimeInterval(minutes * 60)))
    }

    /// Mantiene despierto hasta una hora concreta (si ya pasó hoy, se entiende mañana).
    func enable(until date: Date) {
        var target = date
        while target <= Date() { target = target.addingTimeInterval(24 * 3600) }
        let minutes = Int((target.timeIntervalSinceNow / 60).rounded(.up))
        enable(GhostDuration(minutes: min(max(1, minutes), Self.maxSessionMinutes)))
    }

    // MARK: - Modo Sonámbulo (URL y CLI)

    /// Mantiene también la pantalla encendida. En Modo Ghost se suelta para poder apagarla,
    /// y vuelve al salir. Apagarlo vuelve al reposo normal (la tapa cerrada sigue aparte).
    func setSleepwalker(_ on: Bool) {
        if on {
            setMode(.sleepwalker)
        } else if mode == .sleepwalker {
            setMode(.off)
        }
    }

    func toggleSleepwalker() {
        setSleepwalker(!sleepwalkerActive)
    }

    // MARK: - Modo tapa cerrada

    /// Mantiene el Mac despierto también con la tapa cerrada (`pmset disablesleep`).
    /// La primera vez pide permiso de administrador con el diálogo de macOS.
    /// Es independiente del selector: no enciende ni apaga «Despierto» ni «Sonámbulo».
    func setLidMode(_ on: Bool) {
        guard on else {
            guard lidModeActive else { return }
            lidModeActive = false
            offByUser = true
            reconcile()
            return
        }
        guard !lidAuthorizing else { return }
        refreshBattery()
        if batteryLockout {
            notice = "Modo tapa cerrada no disponible: batería baja sin cargador."
            return
        }
        guard GhostLidManager.isAuthorized else {
            lidAuthorizing = true
            Task.detached(priority: .userInitiated) {
                let result = GhostLidManager.authorize()
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.lidAuthorizing = false
                    switch result {
                    case .success:
                        self.setLidMode(true)
                    case .failure(.cancelled):
                        self.notice = "Modo tapa cerrada cancelado: hace falta tu contraseña una vez."
                    case .failure(.message(let text)):
                        NSLog("Ghost: no se pudo autorizar el Modo tapa cerrada: %@", text)
                        self.notice = "No se pudo autorizar el Modo tapa cerrada. Detalles en Console.app (proceso Ghost)."
                    }
                }
            }
            return
        }
        lidModeActive = true
        notice = "Puedes cerrar la tapa: el Mac seguirá despierto. No lo guardes en una mochila o funda."
        reconcile()
    }

    func toggleLidMode() {
        setLidMode(!lidModeActive)
    }

    private func sessionExpired() {
        guard manualAwake, let end = sessionEndsAt, Date() >= end.addingTimeInterval(-1) else { return }
        // Sin sesión despierta no hay Modo Ghost: se sale de él aunque la pantalla siga apagada
        // (no se enciende; solo deja de reportarse "Modo Ghost activo").
        pendingDisplaySleep?.cancel()
        pendingDisplaySleep = nil
        if curtain.isVisible { curtain.hide() }
        ghostModeActive = false
        disable()
        notice = "Temporizador terminado: el Mac vuelve a su reposo normal."
    }

    // MARK: - Modo Ghost

    /// Atajo global: alterna entre apagar y encender la pantalla.
    func handleHotkey() {
        // Si la pantalla estaba apagada, la propia pulsación ya la despertó a nivel HID
        // un instante antes de que llegue este evento; por eso se mira el despertar reciente.
        let recentlyWoke = Date().timeIntervalSince(power.lastDisplayWakeAt) < 2
        if curtain.isVisible || power.isDisplayAsleep || pendingDisplaySleep != nil || recentlyWoke {
            exitGhostMode()
        } else {
            enterGhostMode()
        }
    }

    func toggleGhostMode() {
        ghostModeActive ? exitGhostMode() : enterGhostMode()
    }

    /// Mantiene el sistema despierto y apaga la pantalla (o muestra la cortina negra).
    func enterGhostMode(forceCurtain: Bool = false) {
        if !manualAwake {
            enable(.indefinite)
            sessionStartedByGhostMode = manualAwake
        }
        if batteryLockout {
            notice = "Modo Ghost no disponible: batería baja sin cargador."
            return
        }

        ghostModeActive = true
        reconcile() // suelta la aserción de pantalla del Modo Sonámbulo antes de apagarla
        onRequestClosePopover?()

        if forceCurtain || settings.useBlackCurtain {
            curtain.show(hint: "Modo Ghost · \(settings.hotkey.display), Esc o doble clic para salir")
        } else {
            scheduleDisplaySleep()
        }
        scheduleStatusWrite()
    }

    func exitGhostMode() {
        pendingDisplaySleep?.cancel()
        pendingDisplaySleep = nil
        ghostModeActive = false
        curtain.hide()
        power.wakeDisplay()
        finishGhostSession()
    }

    /// Al salir del Modo Ghost: si fue él quien abrió la sesión, el Mac vuelve a su reposo normal.
    private func finishGhostSession() {
        if sessionStartedByGhostMode {
            sessionStartedByGhostMode = false
            disable()
        } else {
            reconcile()
        }
    }

    /// Espera a que se suelten las teclas/botones: el key-up del propio atajo o del clic
    /// volvería a encender la pantalla justo después de apagarla.
    private func scheduleDisplaySleep() {
        pendingDisplaySleep?.cancel()
        let keyCode = CGKeyCode(settings.hotkey.keyCode)
        pendingDisplaySleep = Task { @MainActor [weak self] in
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline, GhostController.inputStillHeld(keyCode: keyCode) {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self, !Task.isCancelled else { return }
            self.pendingDisplaySleep = nil
            guard self.ghostModeActive else { return }
            self.power.sleepDisplayNow()
            if self.settings.lockOnGhostMode { GhostSystem.lockScreen() }
        }
    }

    private static func inputStillHeld(keyCode: CGKeyCode) -> Bool {
        let modifiers: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
        if !CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty { return true }
        if CGEventSource.keyState(.combinedSessionState, key: keyCode) { return true }
        if CGEventSource.buttonState(.combinedSessionState, button: .left) { return true }
        return false
    }

    private func displaySleepChanged(_ asleep: Bool) {
        isDisplayAsleep = asleep
        // Si el usuario despierta la pantalla con el ratón/teclado, el Modo Ghost termina.
        if !asleep, ghostModeActive, !curtain.isVisible, pendingDisplaySleep == nil {
            ghostModeActive = false
            finishGhostSession()
        }
        scheduleStatusWrite()
    }

    private func curtainVisibilityChanged(_ visible: Bool) {
        curtainVisible = visible
        if !visible, ghostModeActive, !isDisplayAsleep, pendingDisplaySleep == nil {
            ghostModeActive = false
            finishGhostSession()
        }
        scheduleStatusWrite()
    }

    // MARK: - Atajo

    private func registerHotkey(_ shortcut: GhostShortcut) {
        hotkeyRegistered = hotkeys.register(shortcut)
    }

    /// Vuelve a registrar el atajo guardado (p. ej. al terminar de grabar uno nuevo) y
    /// mantiene `hotkeyRegistered` coherente con el registro real.
    func reregisterHotkey() {
        registerHotkey(settings.hotkey)
    }

    // MARK: - Monitorización, triggers y batería

    private func tick() {
        let now = Date()
        if let cpu = sampler.sampleCPUPercent() {
            cpuUsage = cpu
            if settings.cpuTriggerEnabled, cpu >= Self.cpuThreshold { lastCPUHighAt = now }
        }
        if let rate = sampler.sampleNetworkKBps() {
            networkKBps = rate
            if settings.networkTriggerEnabled, rate >= Self.networkThresholdKBps { lastNetworkHighAt = now }
        }
        if settings.agentTriggerEnabled {
            for name in agentWatcher.busyAgents() { agentLastBusy[name] = now }
        } else {
            agentLastBusy = [:]
        }
        refreshBattery()
        checkThermal()
        if let end = sessionEndsAt, now >= end {
            sessionExpired()
        }
        evaluateTriggers()
        reconcile()
        stats.record(awake: isAwake, screenOff: isAwake && (isDisplayAsleep || curtainVisible))
    }

    /// Guardia de temperatura: con la tapa cerrada el Mac no puede disipar bien el calor
    /// (o está en una mochila). Si macOS avisa de temperatura alta, se suelta ese modo.
    private func checkThermal() {
        let state = ProcessInfo.processInfo.thermalState
        guard lidModeActive, state == .serious || state == .critical else { return }
        lidModeActive = false
        notice = "El Mac está muy caliente: Ghost desactivó «tapa cerrada» para protegerlo. Ábrelo o ponlo en un sitio ventilado."
        reconcile()
    }

    private func settingsDidChange() {
        if !settings.cpuTriggerEnabled { lastCPUHighAt = nil }
        if !settings.networkTriggerEnabled { lastNetworkHighAt = nil }
        refreshBattery()
        evaluateTriggers()
        reconcile()
    }

    private func refreshBattery() {
        let status = PowerSourceReader.read()
        if status != battery { battery = status }

        let isLow = settings.batteryProtectionEnabled
            && status.hasBattery
            && !status.isOnAC
            && (status.percent ?? 100) <= settings.batteryThreshold

        if isLow, !batteryLockout {
            batteryLockout = true
            if curtain.isVisible { curtain.hide() }
            ghostModeActive = false
            lidModeActive = false
            if manualAwake { disable() }
            notice = "Batería al \(status.percent ?? 0)% sin cargador: Ghost se desactivó para protegerla."
        } else if !isLow, batteryLockout {
            batteryLockout = false
            notice = nil
        }
    }

    private func evaluateTriggers() {
        var reasons: [String] = []
        let now = Date()

        if settings.appTriggerEnabled {
            let watched = Set(settings.watchedApps.map { $0.lowercased() })
            if !watched.isEmpty {
                for app in NSWorkspace.shared.runningApplications {
                    let identifiers = [app.bundleIdentifier?.lowercased(), app.localizedName?.lowercased()].compactMap { $0 }
                    guard identifiers.contains(where: { watched.contains($0) }) else { continue }
                    let name = app.localizedName ?? app.bundleIdentifier ?? "App"
                    if !reasons.contains(name) { reasons.append(name) }
                }
            }
        }

        holds = holds.filter { ProcessAlive.check($0.key) }
        for name in holds.values.sorted() where !reasons.contains(name) {
            reasons.append(name)
        }

        if settings.agentTriggerEnabled {
            agentLastBusy = agentLastBusy.filter { now.timeIntervalSince($0.value) < Self.agentCooldown }
            for name in agentLastBusy.keys.sorted() where !reasons.contains(name) {
                reasons.append(name)
            }
        }

        if settings.cpuTriggerEnabled, let last = lastCPUHighAt, now.timeIntervalSince(last) < Self.triggerCooldown {
            reasons.append("CPU")
        }
        if settings.networkTriggerEnabled, let last = lastNetworkHighAt, now.timeIntervalSince(last) < Self.triggerCooldown {
            reasons.append("Red")
        }

        // Lo que el usuario silenció sigue silenciado solo mientras siga presente.
        suppressedTriggers.formIntersection(reasons)
        reasons.removeAll { suppressedTriggers.contains($0) }

        if reasons != triggerReasons { triggerReasons = reasons }
    }

    /// Única fuente de verdad sobre la aserción de energía.
    private func reconcile() {
        let shouldStayAwake = !batteryLockout && (manualAwake || lidModeActive || !triggerReasons.isEmpty)

        let reason: String
        if manualAwake {
            reason = sessionEndsAt == nil ? "Ghost: modo manual" : "Ghost: temporizador"
        } else if lidModeActive {
            reason = "Ghost: tapa cerrada"
        } else {
            reason = "Ghost: trigger (\(triggerReasons.joined(separator: ", ")))"
        }

        if !power.setPreventSleep(shouldStayAwake, reason: reason), shouldStayAwake {
            notice = "macOS rechazó la aserción de energía. Revisa Console.app (proceso Ghost)."
        }
        applyLidMode(lidModeActive && !batteryLockout)

        let keepDisplayOn = sleepwalkerActive && shouldStayAwake && !ghostModeActive
        if !power.setPreventDisplaySleep(keepDisplayOn), keepDisplayOn {
            sleepwalkerActive = false
            notice = "macOS rechazó mantener la pantalla encendida. Revisa Console.app (proceso Ghost)."
        }
        let awake = power.isPreventingSleep
        if awake != isAwake { isAwake = awake }
        handleWhenDone(awake: awake)
        scheduleStatusWrite()
    }

    // MARK: - Al terminar (dormir / bloquear)

    private func handleWhenDone(awake: Bool) {
        defer { wasAwake = awake }
        if awake {
            offByUser = false
            if whenDoneTask != nil {
                whenDoneTask?.cancel()
                whenDoneTask = nil
            }
            return
        }
        let byUser = offByUser
        offByUser = false
        guard wasAwake, !byUser, !batteryLockout, settings.whenDone != .nothing else { return }

        let action = settings.whenDone
        notice = action == .sleep
            ? "Todo terminó. Si nadie toca el Mac, se dormirá en 1 minuto."
            : "Todo terminó. Si nadie toca el Mac, se bloqueará en 1 minuto."
        whenDoneTask?.cancel()
        whenDoneTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.whenDoneTask = nil
            // 2 min sin tocarlo antes de terminar + el minuto de espera.
            guard !self.isAwake, GhostSystem.secondsSinceUserInput >= 180 else {
                self.notice = nil
                return
            }
            self.notice = nil
            switch action {
            case .sleep: GhostSystem.sleepNow()
            case .lock: GhostSystem.lockScreen()
            case .nothing: break
            }
        }
    }

    private func applyLidMode(_ wanted: Bool) {
        guard wanted != lidApplied else { return }
        if GhostLidManager.setSleepDisabled(wanted) {
            lidApplied = wanted
        } else if wanted {
            lidModeActive = false
            notice = "No se pudo activar el Modo tapa cerrada. Vuelve a intentarlo para autorizarlo."
        } else {
            // Se reintenta en el próximo ciclo (cada 5 s).
            notice = "No se pudo restaurar el reposo con la tapa cerrada. En Terminal: sudo pmset -a disablesleep 0"
        }
    }

    // MARK: - Texto de estado

    var statusLine: String {
        if batteryLockout { return "En pausa · batería baja" }
        if ghostModeActive { return curtainVisible ? "Modo Ghost · cortina negra" : "Modo Ghost · pantalla apagada" }
        if manualAwake, sleepwalkerActive { return "Sonámbulo · pantalla siempre encendida" }
        if manualAwake, lidModeActive { return "Despierto · también con la tapa cerrada" }
        if manualAwake { return sessionEndsAt == nil ? "Despierto · sin límite" : "Despierto · temporizador" }
        if lidModeActive { return "Despierto · tapa cerrada" }
        if !triggerReasons.isEmpty { return "Despierto por " + triggerReasons.joined(separator: ", ") }
        return "Inactivo · el Mac duerme con normalidad"
    }

    // MARK: - URL scheme (ghost://…) — también lo usa el CLI

    static func command(from url: URL) -> String {
        if let host = url.host, !host.isEmpty { return host.lowercased() }
        return url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
    }

    /// Procesa comandos de energía. Devuelve false si el comando no es suyo.
    func handle(url: URL) -> Bool {
        guard url.scheme?.lowercased() == "ghost" else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        switch Self.command(from: url) {
        case "on", "enable", "start":
            if let raw = value("minutes") ?? value("hours") {
                // Cualquier app o web puede abrir ghost://: valida antes de convertir a Int
                // (un valor enorme o "inf" desbordaría y cerraría la app).
                let isHours = value("minutes") == nil
                guard let number = Double(raw), number.isFinite, number > 0 else {
                    NSLog("Ghost: duración no válida en %@", url.absoluteString)
                    return true
                }
                let minutes = min(isHours ? number * 60 : number, Double(Self.maxSessionMinutes))
                enable(GhostDuration(minutes: max(1, Int(minutes))))
            } else {
                enable(.indefinite)
            }
        case "off", "disable", "stop":
            turnOff()
        case "extend", "more":
            let raw = value("minutes") ?? "15"
            if let number = Double(raw), number.isFinite, number > 0 {
                extend(minutes: max(1, Int(min(number, Double(Self.maxSessionMinutes)))))
            }
        case "toggle":
            toggleAwake()
        case "sleep", "ghost", "dark", "screen-off":
            enterGhostMode()
        case "curtain":
            enterGhostMode(forceCurtain: true)
        case "wake", "screen-on":
            exitGhostMode()
        case "toggle-ghost":
            handleHotkey()
        case "sonambulo-on", "sleepwalker-on":
            setSleepwalker(true)
        case "sonambulo-off", "sleepwalker-off":
            setSleepwalker(false)
        case "toggle-sonambulo", "toggle-sleepwalker":
            toggleSleepwalker()
        case "lid-on":
            setLidMode(true)
        case "lid-off":
            setLidMode(false)
        case "toggle-lid":
            toggleLidMode()
        case "hold":
            // `ghost run`: mantener despierto mientras viva este proceso.
            guard let raw = value("pid"), let pid = Int32(raw), ProcessAlive.check(pid), holds.count < 64 else { return true }
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._- "))
            let cleaned = String((value("name") ?? "comando").unicodeScalars.filter { allowed.contains($0) }.prefix(40))
            holds[pid] = cleaned.isEmpty ? "comando" : cleaned
            notice = nil
            evaluateTriggers()
            reconcile()
        case "release":
            if let raw = value("pid"), let pid = Int32(raw) { holds[pid] = nil }
            evaluateTriggers()
            reconcile()
        case "status", "refresh":
            tick()
        default:
            return false
        }
        return true
    }

    // MARK: - Archivo de estado para `ghost status`

    static var statusFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Ghost", isDirectory: true).appendingPathComponent("status")
    }

    private func scheduleStatusWrite() {
        guard !statusWriteScheduled else { return }
        statusWriteScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.statusWriteScheduled = false
            self.writeStatusNow()
        }
    }

    private func writeStatusNow() {
        let lines = [
            "running=1",
            "pid=\(ProcessInfo.processInfo.processIdentifier)",
            "awake=\(isAwake ? 1 : 0)",
            "manual=\(manualAwake ? 1 : 0)",
            "ghost_mode=\(ghostModeActive ? 1 : 0)",
            "display_asleep=\(power.isDisplayAsleep ? 1 : 0)",
            "curtain=\(curtain.isVisible ? 1 : 0)",
            "ends_at=\(Int(sessionEndsAt?.timeIntervalSince1970 ?? 0))",
            "triggers=\(triggerReasons.joined(separator: ","))",
            "has_battery=\(battery.hasBattery ? 1 : 0)",
            "battery=\(battery.percent.map(String.init) ?? "-")",
            "on_ac=\(battery.isOnAC ? 1 : 0)",
            "battery_lockout=\(batteryLockout ? 1 : 0)",
            "lid=\(lidApplied ? 1 : 0)",
            "sleepwalker=\(power.isPreventingDisplaySleep ? 1 : 0)",
            "hotkey=\(settings.hotkey.display)",
            "hotkey_ok=\(hotkeyRegistered ? 1 : 0)"
        ]
        let content = lines.joined(separator: "\n") + "\n"
        guard content != lastWrittenStatus else { return }

        let url = Self.statusFileURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: url, atomically: true, encoding: .utf8)
            lastWrittenStatus = content
        } catch {
            NSLog("Ghost: no se pudo escribir el estado: %@", error.localizedDescription)
        }
    }
}
