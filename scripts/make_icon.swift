import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let fm = FileManager.default
let assetDir = "Assets.xcassets"
let iconSetDir = "\(assetDir)/AppIcon.appiconset"
try fm.createDirectory(atPath: iconSetDir, withIntermediateDirectories: true)

func writeFile(_ path: String, content: String) throws {
    try content.write(toFile: path, atomically: true, encoding: .utf8)
}

func generateGeminiIcon(to path: String) throws {
    let size = 1024
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else {
        fatalError("Không thể khởi tạo CGContext")
    }

    // Nền trắng giống app Gemini iOS (opaque RGB, không chứa alpha)
    ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

    // Ngôi sao 4 cánh Gemini
    let c: CGFloat = 512.0
    let r: CGFloat = 350.0
    let k: CGFloat = 46.0

    let star = CGMutablePath()
    star.move(to: CGPoint(x: c, y: c + r))
    star.addCurve(to: CGPoint(x: c + r, y: c), control1: CGPoint(x: c, y: c + k), control2: CGPoint(x: c + k, y: c))
    star.addCurve(to: CGPoint(x: c, y: c - r), control1: CGPoint(x: c + k, y: c), control2: CGPoint(x: c, y: c - k))
    star.addCurve(to: CGPoint(x: c - r, y: c), control1: CGPoint(x: c, y: c - k), control2: CGPoint(x: c - k, y: c))
    star.addCurve(to: CGPoint(x: c, y: c + r), control1: CGPoint(x: c - k, y: c), control2: CGPoint(x: c, y: c + k))
    star.closeSubpath()

    ctx.saveGState()
    ctx.addPath(star)
    ctx.clip()

    let colors: [CGColor] = [
        CGColor(red: 0.11, green: 0.63, blue: 0.89, alpha: 1.0),
        CGColor(red: 0.26, green: 0.52, blue: 0.96, alpha: 1.0),
        CGColor(red: 0.61, green: 0.45, blue: 0.80, alpha: 1.0),
        CGColor(red: 0.85, green: 0.40, blue: 0.44, alpha: 1.0)
    ]
    let locations: [CGFloat] = [0.0, 0.35, 0.70, 1.0]
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: locations) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: c - r, y: c + r),
            end: CGPoint(x: c + r, y: c - r),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    ctx.restoreGState()

    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(
              URL(fileURLWithPath: path) as CFURL,
              UTType.png.identifier as CFString,
              1,
              nil
          ) else {
        fatalError("Không thể xuất file PNG")
    }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

let sourceIcon: String
if fm.fileExists(atPath: "icon.png") {
    sourceIcon = "icon.png"
} else {
    sourceIcon = "\(iconSetDir)/icon-1024.png"
    try generateGeminiIcon(to: sourceIcon)
}

func resize(_ input: String, to output: String, pixels: Int) throws {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
    proc.arguments = ["-s", "format", "png", "-z", "\(pixels)", "\(pixels)", input, "--out", output]
    try proc.run()
    proc.waitUntilExit()
    if proc.terminationStatus != 0 {
        fatalError("Resize lỗi cho \(output)")
    }
}

let iconSizes: [(String, Int)] = [
    ("icon-120.png", 120),
    ("icon-180.png", 180),
    ("icon-152.png", 152),
    ("icon-167.png", 167),
    ("icon-1024.png", 1024)
]

for (name, px) in iconSizes {
    let outPath = "\(iconSetDir)/\(name)"
    if sourceIcon != outPath {
        try resize(sourceIcon, to: outPath, pixels: px)
    }
}

try writeFile("\(assetDir)/Contents.json", content: """
{
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
""")

try writeFile("\(iconSetDir)/Contents.json", content: """
{
  "images" : [
    { "filename" : "icon-120.png", "idiom" : "iphone", "scale" : "2x", "size" : "60x60" },
    { "filename" : "icon-180.png", "idiom" : "iphone", "scale" : "3x", "size" : "60x60" },
    { "filename" : "icon-152.png", "idiom" : "ipad", "scale" : "2x", "size" : "76x76" },
    { "filename" : "icon-167.png", "idiom" : "ipad", "scale" : "2x", "size" : "83.5x83.5" },
    { "filename" : "icon-1024.png", "idiom" : "ios-marketing", "scale" : "1x", "size" : "1024x1024" }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
""")

print("Đã tạo AppIcon.appiconset thành công.")
