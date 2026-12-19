// Saves the app icon in every size, from the same drawing the app animates.
// build.sh compiles this with Sources/DropIcon.swift. Usage: make-icon <output.iconset>
import SwiftUI

@main
struct MakeIcon {
    @MainActor
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            try draw(size).write(to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
            try draw(size * 2).write(to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
        }
    }

    /// macOS icons leave a margin of 100 points in 1024 around the tile.
    @MainActor
    static func draw(_ pixels: Int) -> Data {
        let size = CGFloat(pixels)
        let renderer = ImageRenderer(content: DropIcon.drawing(.still).padding(size * 100 / 1024).frame(width: size, height: size))
        renderer.scale = 1
        return NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
    }
}
