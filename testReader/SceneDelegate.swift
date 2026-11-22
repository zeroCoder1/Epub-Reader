//
//  SceneDelegate.swift
//  testReader
//
//  Created by shrutesh sharma on 22/11/26.
//

import UIKit

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        // The app chrome (library, settings, theme panels) is designed light-only; lock it to
        // light so it doesn't flip with the system. The reader themes its page independently.
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UINavigationController(rootViewController: LibraryViewController())
        self.window = window
        window.makeKeyAndVisible()
    }
}
