import Foundation
import ImageIO
import UniformTypeIdentifiers

// Use PNG-backed ICNS entries, including dedicated Retina representations.
// This also works when the build environment cannot run IconServices.
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let source = CGImageSourceCreateWithURL(input as CFURL, nil)!
let sizes = [("icp4", 16), ("icp5", 32), ("ic07", 128), ("ic08", 256), ("ic09", 512),
             ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512), ("ic10", 1024)]

func chunk(_ type: String, _ bytes: Data) -> Data {
    var length = UInt32(bytes.count + 8).bigEndian
    return Data(type.utf8) + withUnsafeBytes(of: &length) { Data($0) } + bytes
}

var entries = Data()
for (type, size) in sizes {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: size
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
          image.width == size, image.height == size else {
        fatalError("Expected a square icon source of at least 1024 pixels")
    }
    let png = NSMutableData()
    let encoder = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(encoder, image, nil)
    precondition(CGImageDestinationFinalize(encoder))
    entries.append(chunk(type, png as Data))
}

let icon = chunk("icns", entries)
guard let result = CGImageSourceCreateWithData(icon as CFData, nil),
      CGImageSourceGetCount(result) == sizes.count else {
    fatalError("Failed to decode all ICNS representations")
}
try icon.write(to: output, options: .atomic)
