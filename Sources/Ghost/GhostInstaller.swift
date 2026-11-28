import AppKit

// Ayudas para quien descarga Ghost como .dmg o .zip (sin ./install.sh).

@MainActor
enum GhostInstaller {
    private static let skipKey = "skipMoveToApplications"

    // MARK: Mover a Aplicaciones

    /// ¿Está Ghost dentro de /Applications o ~/Applications?
    static var isInApplications: Bool {
        let path = Bundle.main.bundlePath
        return path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/")
    }

    /// Si se abrió desde el .dmg, Descargas o una ubicación temporal, ofrece moverla.
    /// Fuera de Aplicaciones no funcionan bien el inicio automático ni las actualizaciones.
    static func offerMoveIfNeeded() {
        let path = Bundle.main.bundlePath
        guard !isInApplications, path.hasSuffix(".app"),
              !UserDefaults.standard.bool(forKey: skipKey) else { return }

        let alert = NSAlert()
        alert.messageText = "¿Mover Ghost a Aplicaciones?"
        alert.informativeText = "Ghost funciona mejor desde la carpeta Aplicaciones (por ejemplo, para abrirse al iniciar sesión). La copio y la vuelvo a abrir desde ahí."
        alert.addButton(withTitle: "Mover a Aplicaciones")
        alert.addButton(withTitle: "Ahora no")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "No volver a preguntar"
        NSApp.activate()
        let response = alert.runModal()
        if alert.suppressionButton?.state == .on {
            UserDefaults.standard.set(true, forKey: skipKey)
        }
        guard response == .alertFirstButtonReturn else { return }

        if let error = moveToApplications() {
            let failure = NSAlert()
            failure.messageText = "No pude moverla"
            failure.informativeText = error + "\n\nArrástrala tú a la carpeta Aplicaciones desde el Finder."
            failure.runModal()
        }
    }

    /// Copia la app a /Applications (o ~/Applications), le quita la cuarentena, la abre y
    /// cierra esta copia. Devuelve un mensaje si falla.
    private static func moveToApplications() -> String? {
        let fileManager = FileManager.default
        let source = URL(fileURLWithPath: Bundle.main.bundlePath)
        let systemApps = URL(fileURLWithPath: "/Applications")
        let folder = fileManager.isWritableFile(atPath: systemApps.path)
            ? systemApps
            : URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications")
        let destination = folder.appendingPathComponent("Ghost.app")
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destination.path) {
                // Una versión anterior: a la papelera, por si el usuario quiere recuperarla.
                try fileManager.trashItem(at: destination, resultingItemURL: nil)
            }
            try fileManager.copyItem(at: source, to: destination)
        } catch {
            return error.localizedDescription
        }
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-dr", "com.apple.quarantine", destination.path]
        try? xattr.run()
        xattr.waitUntilExit()

        // La copia nueva espera a que esta se cierre antes de abrirse (una sola instancia).
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", destination.path]
        try? relaunch.run()
        NSApp.terminate(nil)
        return nil
    }

    // MARK: Comando `ghost`

    static var bundledCLI: String {
        Bundle.main.bundlePath + "/Contents/Resources/ghost"
    }

    /// Crea /usr/local/bin/ghost apuntando al comando incluido en la app. macOS pide la
    /// contraseña con su diálogo de administrador (solo para crear ese enlace).
    static func installCLI() -> String? {
        let target = bundledCLI
        guard FileManager.default.isExecutableFile(atPath: target) else {
            return "No encuentro el comando dentro de Ghost.app."
        }
        let script = "mkdir -p /usr/local/bin && ln -sf \"$0\" /usr/local/bin/ghost"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e", "on run argv",
            "-e", "do shell script \"/bin/sh -c \" & quoted form of (item 1 of argv) & \" \" & quoted form of (item 2 of argv) with prompt \"Ghost quiere instalar el comando «ghost» en /usr/local/bin.\" with administrator privileges",
            "-e", "end run",
            script, target
        ]
        let errors = Pipe()
        process.standardError = errors
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return error.localizedDescription
        }
        guard process.terminationStatus == 0 else {
            let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return text.contains("-128") ? "Cancelado." : "No se pudo instalar: \(text)"
        }
        return nil
    }
}
