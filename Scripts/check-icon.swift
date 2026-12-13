import Foundation
import ImageIO

// Check the resource resolved by the staged bundle before signing it.
guard let app = Bundle(path: CommandLine.arguments[1]),
      let name = app.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
      name == "Monitor.icns",
      let url = app.url(forResource: name, withExtension: nil),
      let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      CGImageSourceGetType(source) as String? == "com.apple.icns" else {
    print("应用图标配置或文件无效，未发布。")
    exit(1)
}

let sizes = [16, 32, 128, 256, 512].flatMap { [$0, $0 * 2] }
let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
let decoded = (0..<CGImageSourceGetCount(source)).compactMap { index -> Int? in
    guard let image = CGImageSourceCreateImageAtIndex(source, index, options),
          image.width == image.height,
          CGImageSourceGetStatusAtIndex(source, index) == .statusComplete else { return nil }
    return image.width
}
guard decoded.sorted() == sizes.sorted() else {
    print("应用图标损坏或缺少标准尺寸，未发布。")
    exit(1)
}
