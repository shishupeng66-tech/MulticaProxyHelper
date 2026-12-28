#if os(macOS)
  import AppKit
  import ServiceManagement
  if CommandLine.arguments.contains("--disable-login") {
    do {
      if SMAppService.mainApp.status != .notRegistered { try SMAppService.mainApp.unregister() }
      exit(0)
    } catch { exit(2) }
  }
  let app = NSApplication.shared
  let installer = (Bundle.main.object(forInfoDictionaryKey: "MPHInstaller") as? Bool) == true
  app.setActivationPolicy(installer ? .regular : .accessory)
  let delegate: NSApplicationDelegate = installer ? InstallerDelegate() : AppDelegate()
  app.delegate = delegate
  app.run()
#else
  import Foundation
  print(
    "This MVP UI requires macOS. Core policy is portable; Windows platform integration is not implemented."
  )
#endif
