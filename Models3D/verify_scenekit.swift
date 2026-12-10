// Loads a USDZ with SceneKit, prints every node (name, local bbox, world-space bbox centre),
// checks the required names, and writes an offscreen SceneKit snapshot next to the file.
// Usage: swift verify_scenekit.swift <file.usdz> <Name1,Name2,...> [snapshot.png]
import AppKit
import Foundation
import SceneKit

let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: verify <usdz> <names> [png]"); exit(2) }
let url = URL(fileURLWithPath: args[1])
let required = args[2].split(separator: ",").map(String.init)

let scene: SCNScene
do { scene = try SCNScene(url: url, options: nil) } catch { print("LOAD FAILED:", error); exit(1) }

func f(_ v: SCNVector3) -> String { String(format: "(%.2f, %.2f, %.2f)", v.x * 1000, v.y * 1000, v.z * 1000) }

var found = Set<String>()
var depthOf: [ObjectIdentifier: Int] = [ObjectIdentifier(scene.rootNode): 0]
print("upAxis:", (scene.attribute(forKey: SCNScene.Attribute.upAxis.rawValue) as? SCNVector3).map(f) ?? "n/a")
scene.rootNode.enumerateHierarchy { n, _ in
    let d = n.parent.flatMap { depthOf[ObjectIdentifier($0)] }.map { $0 + 1 } ?? 0
    depthOf[ObjectIdentifier(n)] = d
    let (mn, mx) = n.boundingBox
    let c = SCNVector3((mn.x + mx.x) / 2, (mn.y + mx.y) / 2, (mn.z + mx.z) / 2)
    let wc = n.convertPosition(c, to: nil)
    let geo = n.geometry.map { "geo(\($0.elements.count) el, \($0.materials.count) mat)" } ?? ""
    print(String(repeating: "  ", count: d) + (n.name ?? "-"),
          "pos(mm)", f(n.position), "bbox(mm)", f(mn), "-", f(mx), "worldCenter(mm)", f(wc), geo)
    if let nm = n.name { found.insert(nm) }
}
let missing = required.filter { !found.contains($0) }
print(missing.isEmpty ? "ALL REQUIRED NODES PRESENT (\(required.count))" : "MISSING: \(missing)")

// world bbox of everything
let (smn, smx) = scene.rootNode.boundingBox
print("scene bbox(mm)", f(smn), "-", f(smx))

if args.count >= 4 {
    let size = CGSize(width: 1200, height: 800)
    let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    renderer.scene = scene
    scene.background.contents = NSColor(white: 0.7, alpha: 1)
    let cam = SCNNode(); cam.camera = SCNCamera()
    cam.camera!.zNear = 0.001; cam.camera!.zFar = 10; cam.camera!.fieldOfView = 35
    let ctr = SCNVector3((smn.x + smx.x) / 2, (smn.y + smx.y) / 2, (smn.z + smx.z) / 2)
    let ext = max(smx.x - smn.x, smx.y - smn.y, smx.z - smn.z)
    cam.position = SCNVector3(ctr.x - ext * 0.45, ctr.y + ext * 1.0, ctr.z + ext * 1.35)
    cam.look(at: ctr)
    scene.rootNode.addChildNode(cam)
    renderer.pointOfView = cam
    renderer.autoenablesDefaultLighting = true
    let light = SCNNode(); light.light = SCNLight(); light.light!.type = .directional; light.light!.intensity = 900
    light.eulerAngles = SCNVector3(-1.0, -0.5, 0); scene.rootNode.addChildNode(light)
    let amb = SCNNode(); amb.light = SCNLight(); amb.light!.type = .ambient; amb.light!.intensity = 300
    scene.rootNode.addChildNode(amb)
    let img = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
    if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
       let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: args[3]))
        print("snapshot ->", args[3])
    }
}
