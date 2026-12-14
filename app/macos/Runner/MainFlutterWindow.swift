import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    // App Sandbox redirects HOME to the container. Let gh find the same
    // active account as Terminal without changing HOME for other tools.
    if getenv("GH_CONFIG_DIR") == nil, getenv("XDG_CONFIG_HOME") == nil,
       let home = getpwuid(getuid())?.pointee.pw_dir {
      setenv("GH_CONFIG_DIR", String(cString: home) + "/.config/gh", 0)
    }

    // Only the Entire subprocess needs the real home and its CLI context.
    if let home = getpwuid(getuid())?.pointee.pw_dir {
      setenv("YGG_ENTIRE_HOME", home, 1)
    }

    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
