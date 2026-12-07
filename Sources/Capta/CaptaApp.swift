import SwiftUI
import AppKit
import Carbon

@main
struct CaptaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var state = AppState.shared

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(state)
        } label: {
            Image(systemName: state.recording ? "record.circle.fill"
                  : (state.listening ? "waveform.circle.fill" : "waveform.circle"))
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var hotKey: HotKey?
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Vive en la barra de menú (sin ícono en el Dock)
        NSApp.setActivationPolicy(.accessory)

        let state = AppState.shared
        state.showWindow = { [weak self] in self?.showWindow() }

        // ⌃⌥⌘C abre / cierra Capta — convención de Caci: Control+Option+Command + inicial de la app
        hotKey = HotKey { [weak self] in
            Task { @MainActor in self?.toggleWindow() }
        }
        if hotKey?.registered == false {
            state.errorMessage = "El atajo ⌃⌥⌘C ya lo usa otra app. Cerrala o avisame y lo cambiamos."
        }

        // Las fuentes "app" y "placa" de la v0.1 pasaron a "sistema" y "micrófono"
        if let old = UserDefaults.standard.string(forKey: "interfaceUID"), !old.isEmpty, state.micUID.isEmpty {
            state.micUID = old
        }
        // Barra espaciadora = play/stop siempre, aunque algún botón haya quedado con el foco
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 49,                                   // espacio
                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                  !(NSApp.keyWindow?.firstResponder is NSTextView),      // no mientras escribís
                  AppState.shared.tab == .captura else { return event }
            NotificationCenter.default.post(name: .captaTogglePlay, object: nil)
            return nil
        }

        state.applyAppearance()
        LoginItem.set(state.launchAtLogin)

        if state.onboardingDone { state.startListening() }
        // Al prender la Mac arranca escondida; si la abrís vos, muestra la ventana
        if !(LoginItem.launchedInBackground && state.onboardingDone) {
            showWindow()
        }
    }

    func showWindow() {
        if window == nil {
            let hosting = NSHostingController(rootView: MainView().environmentObject(AppState.shared))
            let w = NSWindow(contentViewController: hosting)
            w.title = "Capta"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.backgroundColor = NSColor(Theme.bg)
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 440, height: 860))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func toggleWindow() {
        if let window, window.isVisible, window.isKeyWindow {
            window.orderOut(nil)
        } else {
            showWindow()
        }
    }

    /// Doble clic en Capta.app cuando ya está abierta: muestra la ventana.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.stopListening()
    }
}

extension Notification.Name {
    static let captaTogglePlay = Notification.Name("captaTogglePlay")
}

/// Atajo global con la API de Carbon: funciona en cualquier app sin pedir permiso de accesibilidad.
final class HotKey {
    private static var action: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private(set) var registered = false

    init(action: @escaping () -> Void) {
        HotKey.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
            HotKey.action?()
            return noErr
        }, 1, &spec, nil, &handler)
        let id = EventHotKeyID(signature: OSType(0x43415054), id: 1) // "CAPT"
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_C),
                                         UInt32(controlKey | optionKey | cmdKey),
                                         id, GetApplicationEventTarget(), 0, &ref)
        registered = status == noErr
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}
