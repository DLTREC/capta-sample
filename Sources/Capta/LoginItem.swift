import Foundation

/// Abrir Capta al iniciar sesión, escondida en la barra de menú.
/// Usa un LaunchAgent del usuario (funciona sin la cuenta paga de desarrollador de Apple).
enum LoginItem {
    static let label = "com.dltrecords.capta"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    /// Lo escribe (o lo borra). Se llama en cada arranque para que siga la ubicación actual de la app.
    static func set(_ enabled: Bool) {
        let fm = FileManager.default
        guard enabled else {
            try? fm.removeItem(at: plistURL)
            return
        }
        guard let exe = Bundle.main.executablePath, exe.contains(".app/") else { return }
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [exe, "--background"],
            "RunAtLoad": true,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua"
        ]
        try? fm.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        (plist as NSDictionary).write(to: plistURL, atomically: true)
    }

    static var launchedInBackground: Bool {
        CommandLine.arguments.contains("--background")
    }
}
