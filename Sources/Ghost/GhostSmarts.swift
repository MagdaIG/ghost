import AppKit
import Darwin

// MARK: - Agentes de IA trabajando
//
// Detecta si un agente de programación (Claude Code, Codex, Gemini CLI…) está *trabajando*,
// no solo abierto: suma el tiempo de CPU del agente y de todos sus procesos hijos (tests,
// compilaciones, npm…) entre una muestra y la siguiente. Un agente esperando en la terminal
// gasta ~0 %; trabajando, bastante más. Todo es local (libproc); nada sale del Mac.

final class AgentWatcher {
    /// Nombre exacto del proceso → nombre que ve el usuario. Sensible a mayúsculas a propósito:
    /// "claude" es el CLI; "Claude" es la app de escritorio, que no se vigila.
    static let agents: [String: String] = [
        "claude": "Claude Code",
        "codex": "Codex",
        "gemini": "Gemini CLI",
        "aider": "Aider",
        "opencode": "OpenCode",
        "cursor-agent": "Cursor Agent",
        "goose": "Goose",
        "amp": "Amp",
        "qwen": "Qwen Code"
    ]

    /// % de un núcleo, sumando el agente y sus hijos, a partir del cual se considera que trabaja.
    static let busyPercent: Double = 2

    private var lastCPU: [pid_t: UInt64] = [:]  // ns de CPU por raíz de agente
    private var lastSampleAt: Date?
    private let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(info.numer), UInt64(max(info.denom, 1)))
    }()

    /// Devuelve los nombres de los agentes que han trabajado desde la muestra anterior.
    func busyAgents() -> [String] {
        let now = Date()
        let elapsed = lastSampleAt.map { now.timeIntervalSince($0) }
        lastSampleAt = now

        var parent: [pid_t: pid_t] = [:]
        var roots: [pid_t: String] = [:]
        for pid in Self.allPIDs() where pid > 0 {
            guard let info = Self.bsdInfo(pid) else { continue }
            parent[pid] = pid_t(info.pbi_ppid)
            let name = Self.string(from: info.pbi_name).isEmpty ? Self.string(from: info.pbi_comm) : Self.string(from: info.pbi_name)
            if let display = Self.agents[name] ?? Self.identifyIndirect(pid: pid, name: name) {
                roots[pid] = display
            }
        }
        // Un agente lanzado por otro agente (subagentes) cuenta para el de arriba.
        for pid in Array(roots.keys) {
            var current = parent[pid] ?? 0
            var depth = 0
            while current > 1, depth < 64 {
                if roots[current] != nil { roots[pid] = nil; break }
                current = parent[current] ?? 0
                depth += 1
            }
        }
        guard !roots.isEmpty else {
            lastCPU = [:]
            return []
        }

        // Cada proceso suma a la raíz de agente más cercana entre sus antepasados.
        var totals: [pid_t: UInt64] = [:]
        for pid in parent.keys {
            var current = pid
            var depth = 0
            while depth < 64 {
                if roots[current] != nil { break }
                guard let next = parent[current], next > 1, next != current else { current = 0; break }
                current = next
                depth += 1
            }
            guard current > 0, roots[current] != nil, let cpu = cpuNanoseconds(pid) else { continue }
            totals[current, default: 0] &+= cpu
        }

        var busy: [String] = []
        if let elapsed, elapsed > 0 {
            for (root, total) in totals {
                guard let previous = lastCPU[root], total >= previous else { continue }
                let percent = Double(total - previous) / (elapsed * 1_000_000_000) * 100
                if percent >= Self.busyPercent, let name = roots[root], !busy.contains(name) {
                    busy.append(name)
                }
            }
        }
        lastCPU = totals
        return busy.sorted()
    }

    /// Agentes que no se llaman como su comando: el instalador nativo de Claude Code ejecuta
    /// `~/.local/share/claude/versions/2.1.x` (el proceso se llama "2.1.x"), y las
    /// instalaciones por npm corren como `node …/claude-code/cli.js`.
    private static func identifyIndirect(pid: pid_t, name: String) -> String? {
        let looksLikeVersion = name.first?.isNumber == true && name.contains(".")
        let isRuntime = ["node", "bun", "deno"].contains(name)
        guard looksLikeVersion || isRuntime else { return nil }

        if looksLikeVersion, let path = executablePath(pid) {
            if path.contains("/claude/versions/") { return "Claude Code" }
            if path.contains("/codex/") { return "Codex" }
            return nil
        }
        guard let arguments = processArguments(pid) else { return nil }
        let joined = arguments.prefix(3).joined(separator: " ")
        let markers: [(String, String)] = [
            ("@anthropic-ai/claude-code", "Claude Code"),
            ("/bin/claude", "Claude Code"),
            ("@openai/codex", "Codex"),
            ("/bin/codex", "Codex"),
            ("@google/gemini-cli", "Gemini CLI"),
            ("/bin/gemini", "Gemini CLI"),
            ("opencode", "OpenCode")
        ]
        return markers.first { joined.contains($0.0) }?.1
    }

    private static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    /// argv del proceso (KERN_PROCARGS2). Solo se pide para unos pocos candidatos.
    private static func processArguments(_ pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }
        let argc = buffer.withUnsafeBytes { Int($0.load(as: Int32.self)) }
        var index = 4
        while index < size, buffer[index] != 0 { index += 1 }   // ruta del ejecutable
        while index < size, buffer[index] == 0 { index += 1 }   // relleno
        var arguments: [String] = []
        while arguments.count < min(argc, 8), index < size {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            arguments.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return arguments
    }

    // MARK: libproc

    private static func allPIDs() -> [pid_t] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var buffer = [pid_t](repeating: 0, count: Int(estimate) + 128)
        let count = buffer.withUnsafeMutableBytes { raw in
            proc_listallpids(raw.baseAddress, Int32(raw.count))
        }
        return count > 0 ? Array(buffer.prefix(Int(count))) : []
    }

    private static func bsdInfo(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    private func cpuNanoseconds(_ pid: pid_t) -> UInt64? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
        let ticks = info.pti_total_user &+ info.pti_total_system
        return ticks / timebase.denom * timebase.numer
    }

    private static func string<T>(from tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}

// MARK: - Procesos que piden mantener el Mac despierto (`ghost run`)

enum ProcessAlive {
    static func check(_ pid: pid_t) -> Bool {
        guard pid > 1 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }
}

// MARK: - Inactividad del usuario y acciones de sistema

enum GhostSystem {
    /// Segundos desde la última pulsación, clic o movimiento del ratón.
    static var secondsSinceUserInput: TimeInterval {
        let anyInput = CGEventType(rawValue: ~0)!
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    /// Duerme el Mac ya (no necesita contraseña).
    static func sleepNow() {
        run("/usr/bin/pmset", ["sleepnow"])
    }

    /// Bloquea la sesión al instante (como ⌃⌘Q). Si no se puede, al menos apaga la pantalla.
    static func lockScreen() {
        typealias LockFunction = @convention(c) () -> Int32
        let path = "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login"
        if let handle = dlopen(path, RTLD_LAZY), let symbol = dlsym(handle, "SACLockScreenImmediate") {
            _ = unsafeBitCast(symbol, to: LockFunction.self)()
            return
        }
        run("/usr/bin/pmset", ["displaysleepnow"])
    }

    private static func run(_ path: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try? process.run()
    }
}

// MARK: - Resumen del día

/// Cuánto tiempo estuvo el Mac despierto gracias a Ghost hoy, y cuánto de ese tiempo con la
/// pantalla apagada (Modo Ghost). Se guarda en UserDefaults y se reinicia cada día.
@MainActor
final class GhostStats: ObservableObject {
    static let shared = GhostStats()

    @Published private(set) var awakeSeconds: TimeInterval = 0
    @Published private(set) var screenOffSeconds: TimeInterval = 0

    private let defaults = UserDefaults.standard
    private var day: String = ""
    private var lastTick: Date?

    private init() {
        day = defaults.string(forKey: "stats.day") ?? ""
        if day == Self.today {
            awakeSeconds = defaults.double(forKey: "stats.awake")
            screenOffSeconds = defaults.double(forKey: "stats.screenOff")
        } else {
            day = Self.today
        }
    }

    func record(awake: Bool, screenOff: Bool) {
        let now = Date()
        defer { lastTick = now }
        if day != Self.today {
            day = Self.today
            awakeSeconds = 0
            screenOffSeconds = 0
        }
        guard let lastTick else { return }
        // Si el Mac durmió entre dos muestras, ese hueco no cuenta.
        let delta = min(now.timeIntervalSince(lastTick), GhostController.monitorInterval * 3)
        guard delta > 0, awake else { return }
        awakeSeconds += delta
        if screenOff { screenOffSeconds += delta }
        defaults.set(day, forKey: "stats.day")
        defaults.set(awakeSeconds, forKey: "stats.awake")
        defaults.set(screenOffSeconds, forKey: "stats.screenOff")
    }

    private static var today: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    static func format(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}
