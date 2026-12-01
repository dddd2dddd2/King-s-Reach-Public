import ObjectiveC
import Tauri
import UIKit

private struct SetOrientationArgs: Decodable {
  let mode: String
}

/// Restricts the app's interface to the selected orientation.
///
/// The shell opts into the UIScene lifecycle through its Info.plist
/// (`UIApplicationSceneManifest` -> `TaoSceneDelegate`), so iOS 16+ rotates
/// through `UIWindowScene.requestGeometryUpdate`, the only way to rotate the
/// real WebView viewport without touching safe areas. A pre-16 system, or a
/// shell without a scene, falls back to the legacy device rotation. The root
/// view controller's `supportedInterfaceOrientations` is hooked in both cases,
/// otherwise the lock would be lost as soon as the device itself rotates.
@objc(OrientationPlugin)
public class OrientationPlugin: Plugin {
  /// `nil` means automatic: the interface follows the device again.
  private static var lockedMask: UIInterfaceOrientationMask?
  private static var hookedClasses = Set<ObjectIdentifier>()
  /// Guards a late failure from an older request clearing a newer lock.
  private static var lockGeneration = 0
  private static let hookLock = NSLock()

  @objc public func setOrientation(_ invoke: Invoke) throws {
    let args = try invoke.parseArgs(SetOrientationArgs.self)
    // `PluginManager.shared` is internal to the Tauri module; the instance's
    // public `manager` accessor is the supported way to obtain the webview's
    // root controller.
    DispatchQueue.main.async {
      OrientationPlugin.apply(
        mode: args.mode, invoke: invoke, preferredRoot: self.manager.viewController)
    }
  }

  private static func apply(mode: String, invoke: Invoke, preferredRoot: UIViewController?) {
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

    guard let root = rootViewController(preferred: preferredRoot) else {
      invoke.reject("no active view controller for the orientation lock")
      return
    }
    guard installOrientationHooks(on: root) else {
      invoke.reject("the root view controller cannot be locked safely")
      return
    }

    lockGeneration += 1
    let generation = lockGeneration
    lockedMask = mask

    var settled = false
    let finish: (String?) -> Void = { failure in
      DispatchQueue.main.async {
        guard !settled else { return }
        settled = true

        if let failure = failure {
          // Failure must also release the mask: the frontend falls back to
          // auto, and it would otherwise be left behind a stale native lock.
          if OrientationPlugin.lockGeneration == generation {
            OrientationPlugin.lockedMask = nil
            refresh(root)
          }
          invoke.reject(failure)
        } else {
          invoke.resolve()
        }
      }
    }

    guard let scene = root.view.window?.windowScene ?? activeWindowScene() else {
      // Legacy app-delegate lifecycle: no UIWindowScene to drive.
      applyWithoutScene(mask: mask, root: root, finish: finish)
      return
    }

    guard #available(iOS 16.0, *) else {
      applyWithoutScene(mask: mask, root: root, finish: finish)
      return
    }

    root.setNeedsUpdateOfSupportedInterfaceOrientations()

    guard let desired = mask else {
      // Auto only releases the lock; a geometry refusal is harmless because
      // the interface follows the device again.
      if let unlocked = deviceMatchingMask() {
        scene.requestGeometryUpdate(
          .iOS(interfaceOrientations: unlocked), errorHandler: nil)
      }
      finish(nil)
      return
    }

    var sceneHandled = false
    let fallbackToLegacy: () -> Void = {
      // The geometry error handler may be called off the main queue. Also,
      // a newer selection may have landed while this request was waiting; a
      // stale fallback must never rotate the device back to the old mode.
      DispatchQueue.main.async {
        guard OrientationPlugin.lockGeneration == generation else { return }
        if sceneHandled { return }
        sceneHandled = true
        rotateLegacy(to: desired)
        verify(root: root, desired: desired, attempts: 0) { matched in
          finish(matched ? nil : "orientation request did not take effect")
        }
      }
    }

    let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: desired)
    scene.requestGeometryUpdate(preferences) { _ in
      // A scene can exist while the legacy shell keeps ownership of the window;
      // the geometry request is then ignored or refused.
      fallbackToLegacy()
    }
    verify(scene: scene, desired: desired, attempts: 0) { matched in
      if matched {
        if sceneHandled { return }
        sceneHandled = true
        finish(nil)
      } else {
        fallbackToLegacy()
      }
    }
  }

  /// Rotation without `UIWindowScene` (legacy lifecycle, also used before iOS 16).
  private static func applyWithoutScene(
    mask: UIInterfaceOrientationMask?,
    root: UIViewController,
    finish: @escaping (String?) -> Void
  ) {
    guard let desired = mask else {
      // Auto must also tell iOS 16 to re-read the now-wide-open mask, otherwise
      // a no-scene shell can stay in the old orientation until it is moved.
      if #available(iOS 16.0, *) {
        root.setNeedsUpdateOfSupportedInterfaceOrientations()
      }
      UIViewController.attemptRotationToDeviceOrientation()
      finish(nil)
      return
    }
    // iOS 16 deprecated both setValue and attemptRotationToDeviceOrientation.
    // Re-checking the swizzled mask is the remaining way to make the interface
    // rotate when the app has no UIWindowScene; the legacy calls stay for older
    // systems and as a second trigger.
    if #available(iOS 16.0, *) {
      root.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
    rotateLegacy(to: desired)
    verify(root: root, desired: desired, attempts: 0) { matched in
      finish(matched ? nil : "orientation request did not take effect")
    }
  }

  private static func rotateLegacy(to mask: UIInterfaceOrientationMask) {
    let target: UIInterfaceOrientation =
      mask.contains(.landscapeLeft) ? .landscapeRight : .portrait
    UIDevice.current.setValue(target.rawValue, forKey: "orientation")
    UIViewController.attemptRotationToDeviceOrientation()
  }

  private static func refresh(_ root: UIViewController) {
    if #available(iOS 16.0, *) {
      root.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
    UIViewController.attemptRotationToDeviceOrientation()
  }

  private static func verify(
    scene: UIWindowScene,
    desired: UIInterfaceOrientationMask,
    attempts: Int,
    completion: @escaping (Bool) -> Void
  ) {
    if attempts >= 12 {
      completion(false)
      return
    }
    if matches(desired, scene.interfaceOrientation) {
      completion(true)
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
      verify(scene: scene, desired: desired, attempts: attempts + 1, completion: completion)
    }
  }

  private static func verify(
    root: UIViewController,
    desired: UIInterfaceOrientationMask,
    attempts: Int,
    completion: @escaping (Bool) -> Void
  ) {
    if attempts >= 12 {
      completion(false)
      return
    }
    if matches(desired, root.interfaceOrientation) {
      completion(true)
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
      verify(root: root, desired: desired, attempts: attempts + 1, completion: completion)
    }
  }

  /// Swizzles `supportedInterfaceOrientations` / `shouldAutorotate` on the app's
  /// own root controller class. Only that class is touched, never UIViewController.
  /// Returns false when the root is a plain UIViewController, where swizzling
  /// would change every controller in the app.
  private static func installOrientationHooks(on viewController: UIViewController) -> Bool {
    let cls: AnyClass = type(of: viewController)
    let identifier = ObjectIdentifier(cls)
    guard identifier != ObjectIdentifier(UIViewController.self) else { return false }

    hookLock.lock()
    defer { hookLock.unlock() }
    if hookedClasses.contains(identifier) { return true }

    let supportedSelector = #selector(getter: UIViewController.supportedInterfaceOrientations)
    guard let supportedMethod = class_getInstanceMethod(cls, supportedSelector) else {
      return false
    }
    let supportedBlock: @convention(block) (AnyObject) -> UInt = { _ in
      (OrientationPlugin.lockedMask ?? .all).rawValue
    }
    let supportedImplementation = imp_implementationWithBlock(supportedBlock)
    if !class_addMethod(
      cls, supportedSelector, supportedImplementation, method_getTypeEncoding(supportedMethod))
    {
      method_setImplementation(supportedMethod, supportedImplementation)
    }

    let rotateSelector = #selector(getter: UIViewController.shouldAutorotate)
    if let rotateMethod = class_getInstanceMethod(cls, rotateSelector) {
      let rotateBlock: @convention(block) (AnyObject) -> Bool = { _ in true }
      let rotateImplementation = imp_implementationWithBlock(rotateBlock)
      if !class_addMethod(
        cls, rotateSelector, rotateImplementation, method_getTypeEncoding(rotateMethod))
      {
        method_setImplementation(rotateMethod, rotateImplementation)
      }
    }

    hookedClasses.insert(identifier)
    return true
  }

  private static func rootViewController(preferred: UIViewController?) -> UIViewController? {
    if let controller = preferred {
      return topmost(controller)
    }
    // `manager.viewController` can be nil in release builds (the same issue
    // affects other Tauri plugins). The app delegate lifecycle still exposes
    // its windows here.
    let windows = UIApplication.shared.windows
    if let root = windows.first(where: { $0.isKeyWindow })?.rootViewController
      ?? windows.first?.rootViewController
    {
      return topmost(root)
    }
    guard let scene = activeWindowScene() else { return nil }
    let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController
      ?? scene.windows.first?.rootViewController
    return root.map { topmost($0) }
  }

  /// The plugin can be handed a child controller; walk up to the window's root
  /// so the orientation mask is applied where UIKit asks for it.
  private static func topmost(_ controller: UIViewController) -> UIViewController {
    var current = controller
    while let parent = current.parent {
      current = parent
    }
    return current
  }

  private static func activeWindowScene() -> UIWindowScene? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
  }

  /// The physical device orientation, if it is currently one of the two locked axes.
  private static func deviceMatchingMask() -> UIInterfaceOrientationMask? {
    let orientation = UIDevice.current.orientation
    if orientation.isLandscape { return [.landscapeLeft, .landscapeRight] }
    // `.isPortrait` is also true for upside-down; check it first so Auto on an
    // upside-down iPad follows the device instead of snapping upright.
    if orientation == .portraitUpsideDown { return .portraitUpsideDown }
    if orientation.isPortrait { return .portrait }
    return nil
  }

  /// `.unknown` means UIKit has not resolved an interface orientation yet;
  /// counting it as a match would resolve a request that rotated nothing.
  private static func matches(
    _ desired: UIInterfaceOrientationMask,
    _ orientation: UIInterfaceOrientation
  ) -> Bool {
    let actual = interfaceMask(for: orientation)
    return !actual.isEmpty && desired.contains(actual)
  }

  private static func interfaceMask(for orientation: UIInterfaceOrientation)
    -> UIInterfaceOrientationMask
  {
    switch orientation {
    case .portrait:
      return .portrait
    case .portraitUpsideDown:
      return .portraitUpsideDown
    case .landscapeLeft:
      return .landscapeLeft
    case .landscapeRight:
      return .landscapeRight
    case .unknown:
      return []
    @unknown default:
      return []
    }
  }
}

@_cdecl("init_plugin_orientation")
public func initPlugin() -> Plugin {
  return OrientationPlugin()
}
