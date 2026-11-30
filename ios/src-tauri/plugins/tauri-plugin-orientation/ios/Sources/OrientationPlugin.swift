import ObjectiveC
import Tauri
import UIKit

private struct SetOrientationArgs: Decodable {
  let mode: String
}

/// Restricts the app's interface to the selected orientation.
///
/// iOS 16+ owns rotation through `UIWindowScene.requestGeometryUpdate`, which is
/// the only way to rotate the real WebView viewport (and therefore keep the
/// safe area and the game's scale wrapper correct). The root view controller's
/// `supportedInterfaceOrientations` is hooked as well, otherwise the lock would
/// be lost as soon as the device itself rotates.
@objc(OrientationPlugin)
public class OrientationPlugin: Plugin {
  /// `nil` means automatic: the interface follows the device again.
  private static var lockedMask: UIInterfaceOrientationMask?
  private static var hookedClasses = Set<ObjectIdentifier>()
  private static let hookLock = NSLock()

  @objc public func setOrientation(_ invoke: Invoke) throws {
    let args = try invoke.parseArgs(SetOrientationArgs.self)
    DispatchQueue.main.async {
      OrientationPlugin.apply(mode: args.mode, invoke: invoke)
    }
  }

  private static func apply(mode: String, invoke: Invoke) {
    let mask: UIInterfaceOrientationMask?
    switch mode {
    case "auto":
      mask = nil
    case "portrait":
      mask = .portrait
    case "landscape":
      mask = [.landscapeLeft, .landscapeRight]
    default:
      invoke.reject("unsupported orientation mode: \(mode)")
      return
    }

    guard let root = rootViewController(for: invoke) else {
      invoke.reject("no active view controller for the orientation lock")
      return
    }
    guard let scene = root.view.window?.windowScene ?? activeWindowScene() else {
      invoke.reject("no active window scene for the orientation lock")
      return
    }

    installOrientationHooks(on: root)
    lockedMask = mask

    if #available(iOS 16.0, *) {
      root.setNeedsUpdateOfSupportedInterfaceOrientations()

      let preferences: UIWindowScene.GeometryPreferences
      if let mask = mask {
        preferences = .iOS(interfaceOrientations: mask)
      } else if let unlocked = deviceMatchingMask() {
        // Auto: relax the lock and snap back to the device's physical orientation
        // right away instead of waiting for the next physical rotation.
        preferences = .iOS(interfaceOrientations: unlocked)
      } else {
        invoke.resolve()
        return
      }

      // requestGeometryUpdate only reports failures. Resolve after a short grace
      // period so a rejected request can still reject the command.
      var settled = false
      let finish: (String?) -> Void = { failure in
        DispatchQueue.main.async {
          guard !settled else { return }
          settled = true
          if let failure = failure {
            invoke.reject(failure)
          } else {
            invoke.resolve()
          }
        }
      }

      scene.requestGeometryUpdate(preferences) { error in
        finish("orientation request failed: \(error.localizedDescription)")
      }

      if mask != nil {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
          finish(nil)
        }
      } else {
        finish(nil)
      }
    } else {
      if let mask = mask {
        let target: UIInterfaceOrientation =
          mask.contains(.landscapeLeft) ? .landscapeRight : .portrait
        UIDevice.current.setValue(target.rawValue, forKey: "orientation")
      }
      UIViewController.attemptRotationToDeviceOrientation()
      invoke.resolve()
    }
  }

  /// Swizzles `supportedInterfaceOrientations` / `shouldAutorotate` on the app's
  /// own root controller class. Only that class is touched, never UIViewController.
  private static func installOrientationHooks(on viewController: UIViewController) {
    let cls: AnyClass = type(of: viewController)
    let identifier = ObjectIdentifier(cls)

    hookLock.lock()
    defer { hookLock.unlock() }
    guard !hookedClasses.contains(identifier) else { return }

    let supportedSelector = #selector(getter: UIViewController.supportedInterfaceOrientations)
    if let inherited = class_getInstanceMethod(cls, supportedSelector) {
      let block: @convention(block) (AnyObject) -> UInt = { _ in
        (OrientationPlugin.lockedMask ?? .all).rawValue
      }
      let implementation = imp_implementationWithBlock(block)
      if !class_addMethod(
        cls, supportedSelector, implementation, method_getTypeEncoding(inherited))
      {
        method_setImplementation(inherited, implementation)
      }
    }

    let rotateSelector = #selector(getter: UIViewController.shouldAutorotate)
    if let inherited = class_getInstanceMethod(cls, rotateSelector) {
      let block: @convention(block) (AnyObject) -> Bool = { _ in true }
      let implementation = imp_implementationWithBlock(block)
      if !class_addMethod(cls, rotateSelector, implementation, method_getTypeEncoding(inherited)) {
        method_setImplementation(inherited, implementation)
      }
    }

    hookedClasses.insert(identifier)
  }

  private static func rootViewController(for invoke: Invoke) -> UIViewController? {
    if let window = invoke.viewController?.view.window, let root = window.rootViewController {
      return root
    }
    guard let scene = activeWindowScene() else { return nil }
    return scene.windows.first(where: { $0.isKeyWindow })?.rootViewController
      ?? scene.windows.first?.rootViewController
  }

  private static func activeWindowScene() -> UIWindowScene? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
  }

  /// The physical device orientation, if it is currently one of the two locked axes.
  private static func deviceMatchingMask() -> UIInterfaceOrientationMask? {
    let orientation = UIDevice.current.orientation
    if orientation.isLandscape { return [.landscapeLeft, .landscapeRight] }
    if orientation.isPortrait { return .portrait }
    return nil
  }
}

@_cdecl("init_plugin_orientation")
public func initPlugin() -> Plugin {
  return OrientationPlugin()
}
