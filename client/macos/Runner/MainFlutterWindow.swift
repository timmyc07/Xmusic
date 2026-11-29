import Cocoa
import FlutterMacOS
import MediaPlayer

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let channel = FlutterMethodChannel(name: "xmusic/media", binaryMessenger: flutterViewController.engine.binaryMessenger)
    let center = MPRemoteCommandCenter.shared()
    for (command, name) in [(center.playCommand, "play"), (center.pauseCommand, "pause"),
                            (center.togglePlayPauseCommand, "toggle"), (center.nextTrackCommand, "next"),
                            (center.previousTrackCommand, "previous")] {
      command.isEnabled = true
      command.addTarget { _ in
        DispatchQueue.main.async { channel.invokeMethod(name, arguments: nil) }
        return .success
      }
    }
    channel.setMethodCallHandler { call, result in
      guard call.method == "metadata", let args = call.arguments as? [String: Any] else {
        result(FlutterMethodNotImplemented); return
      }
      let info = MPNowPlayingInfoCenter.default()
      info.nowPlayingInfo = [MPMediaItemPropertyTitle: args["title"] as? String ?? "",
                             MPMediaItemPropertyArtist: args["artist"] as? String ?? ""]
      info.playbackState = args["playing"] as? Bool == true ? .playing : .paused
      result(nil)
    }

    super.awakeFromNib()
  }
}
