import Flutter
import UIKit
import comicnotes_ipad

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
                      options connectionOptions: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    // File URLs keep their original security-scoped inbox/lease lifecycle.
    IPadFileAccess.inbox.receive(connectionOptions.urlContexts.map { $0.url })
    for context in connectionOptions.urlContexts where !context.url.isFileURL {
      ComicNotesIPadPlugin.receive(context.url)
    }
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    IPadFileAccess.inbox.receive(URLContexts.map { $0.url })
    let unhandled = Set(URLContexts.filter {
      !$0.url.isFileURL && !ComicNotesIPadPlugin.receive($0.url)
    })
    if !unhandled.isEmpty { super.scene(scene, openURLContexts: unhandled) }
  }
}
