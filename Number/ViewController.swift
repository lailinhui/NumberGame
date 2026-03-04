//
//  ViewController.swift
//  Number
//
//  Created by laisx on 2026/3/4.
//

import Cocoa
import SpriteKit

class ViewController: NSViewController {
    @IBOutlet var skView: SKView!

    override func viewDidLoad() {
        super.viewDidLoad()

        guard let view = skView else { return }

        let scene = GameScene(size: view.bounds.size)
        scene.scaleMode = .resizeFill
        view.presentScene(scene)

        view.ignoresSiblingOrder = true
        view.showsFPS = false
        view.showsNodeCount = false
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(skView)
    }
}
