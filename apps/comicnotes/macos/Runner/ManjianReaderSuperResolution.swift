import CoreML
import CryptoKit
import FlutterMacOS
import Foundation
import ImageIO
import UniformTypeIdentifiers

final class ManjianReaderSuperResolution {
  static func register(with messenger: FlutterBinaryMessenger) {
    let service = ManjianReaderSuperResolution()
    let channel = FlutterMethodChannel(
      name: "comicnotes/reader-super-resolution", binaryMessenger: messenger)
    channel.setMethodCallHandler(service.handle)
  }

  private let worker = DispatchQueue(label: "comicnotes.reader-super-resolution", qos: .utility)
  private let store = Waifu2xPageModel(directory: Waifu2xPageModel.storageDirectory())
  // Flutter invokes this channel on the platform thread. Only one page job
  // is admitted, and install/remove can wait for it without admitting more.
  private var changingModel = false
  private var processingPage = false

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "status": result(store.isInstalled ? "ready" : "missing")
    case "install": changeModel(install: true, result: result)
    case "remove": changeModel(install: false, result: result)
    case "upscale":
      guard !changingModel, !processingPage, store.isInstalled,
        let image = call.arguments as? FlutterStandardTypedData,
        !image.data.isEmpty, image.data.count <= Waifu2xPageModel.maximumInputBytes
      else { result(nil); return }
      processingPage = true
      worker.async { [self] in
        let output = autoreleasepool { try? store.upscale(image.data) }
        DispatchQueue.main.async { [self] in
          processingPage = false
          result(output.map { FlutterStandardTypedData(bytes: $0) })
        }
      }
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func changeModel(install: Bool, result: @escaping FlutterResult) {
    guard !changingModel else {
      result(FlutterError(code: "model_busy", message: "画质模型正在更新。", details: nil))
      return
    }
    guard store.directory != nil else {
      result(FlutterError(code: "model_storage_unavailable", message: "画质模型存储不可用。", details: nil))
      return
    }
    if install && store.isInstalled { result(nil); return }
    changingModel = true
    if !install {
      worker.async { [self] in
        do {
          try store.remove()
          finishModelChange(result)
        } catch {
          finishModelChange(result, error: ("model_remove_failed", "无法移除画质模型，请重试。"))
        }
      }
      return
    }

    let options = URLSessionConfiguration.ephemeral
    options.timeoutIntervalForResource = 45
    let session = URLSession(configuration: options)
    session.downloadTask(with: Waifu2xPageModel.source) { [self] file, response, error in
      defer { session.finishTasksAndInvalidate() }
      guard error == nil, (response as? HTTPURLResponse)?.statusCode == 200,
        let file, let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
        size == Waifu2xPageModel.byteCount,
        let bytes = try? Data(contentsOf: file)
      else {
        finishModelChange(result, error: ("model_download_failed", "无法下载画质模型，请检查网络后重试。"))
        return
      }
      worker.async { [self] in
        do {
          try store.install(bytes)
          finishModelChange(result)
        } catch {
          finishModelChange(result, error: ("model_install_failed", "无法验证或安装画质模型，请重试。"))
        }
      }
    }.resume()
  }

  private func finishModelChange(_ result: @escaping FlutterResult, error: (String, String)? = nil) {
    DispatchQueue.main.async { [self] in
      changingModel = false
      if let (code, message) = error {
        result(FlutterError(code: code, message: message, details: nil))
      } else {
        result(nil)
      }
    }
  }
}

// Upconv anime 2× + noise level 1, converted from waifu2x-caffe by Yi Xie.
// https://github.com/imxieyi/waifu2x-ios/blob/5676e6258e580e5940628811123f8402950013e3/LICENSE
final class Waifu2xPageModel {
  static let source = URL(string: "https://raw.githubusercontent.com/imxieyi/waifu2x-ios/5676e6258e580e5940628811123f8402950013e3/waifu2x/models/up_anime_noise1_scale2x_model.mlmodel")!
  static let byteCount = 2_211_033
  private static let digest = "e04d3b26e93498d3183b9a4e27af8d5688e62e276554d03c1103646c66969f6b"
  static let maximumInputBytes = 8 * 1024 * 1024
  private static let maximumPixels = 1_000_000
  private static let maximumSide = 1_536
  private static let tileSide = 142
  private static let halo = 7
  private static let inputSide = tileSide + halo * 2
  private static let outputSide = tileSide * 2
  private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

  private enum Failure: Error { case storage, invalidModel, unexpectedOutput }

  let directory: URL?
  private let files = FileManager.default
  private var model: MLModel?

  init(directory: URL?) { self.directory = directory }

  private var installed: URL? {
    directory?.appendingPathComponent("waifu2x-5676e625.mlmodelc", isDirectory: true)
  }

  var isInstalled: Bool {
    guard let installed else { return false }
    var directory: ObjCBool = false
    return files.fileExists(atPath: installed.path, isDirectory: &directory) && directory.boolValue
  }

  static func storageDirectory() -> URL? {
    let arguments = ProcessInfo.processInfo.arguments
    let flag = "--manjian-acceptance-workspace"
    if let index = arguments.firstIndex(of: flag) {
      guard arguments.indices.contains(index + 1) else { return nil }
      return acceptanceDirectory(arguments[index + 1])
    }
    if let argument = arguments.first(where: { $0.hasPrefix(flag + "=") }) {
      return acceptanceDirectory(String(argument.dropFirst(flag.count + 1)))
    }
    #if DEBUG
    if let workspace = ProcessInfo.processInfo.environment["MANJIAN_ACCEPTANCE_WORKSPACE"] {
      return acceptanceDirectory(workspace)
    }
    #endif
    guard let identifier = Bundle.main.bundleIdentifier,
      let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    else { return nil }
    return support.appendingPathComponent(identifier, isDirectory: true)
      .appendingPathComponent("reader-super-resolution", isDirectory: true)
  }

  private static func acceptanceDirectory(_ path: String) -> URL? {
    guard path.hasPrefix("/") else { return nil }
    var isDirectory: ObjCBool = false
    let workspace = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    guard workspace.path != "/",
      FileManager.default.fileExists(atPath: workspace.path, isDirectory: &isDirectory),
      isDirectory.boolValue
    else { return nil }
    return workspace.appendingPathComponent("reader-super-resolution", isDirectory: true)
  }

  func install(_ bytes: Data) throws {
    guard let directory, let installed else { throw Failure.storage }
    guard bytes.count == Self.byteCount,
      SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == Self.digest
    else { throw Failure.invalidModel }
    if isInstalled { return }

    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    let staging = directory.appendingPathComponent(".install-\(UUID().uuidString)", isDirectory: true)
    try files.createDirectory(at: staging, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: staging) }
    let source = staging.appendingPathComponent("waifu2x.mlmodel")
    try bytes.write(to: source)
    let compiled = try MLModel.compileModel(at: source)
    defer { try? files.removeItem(at: compiled) }
    let candidate = staging.appendingPathComponent("compiled.mlmodelc", isDirectory: true)
    try files.moveItem(at: compiled, to: candidate)
    _ = try load(candidate)
    // Publish only a complete, loadable directory on the same volume.
    try files.moveItem(at: candidate, to: installed)
  }

  func remove() throws {
    guard let directory, let installed else { throw Failure.storage }
    guard isInstalled else { return }
    let removed = directory.appendingPathComponent(".removed-\(UUID().uuidString)", isDirectory: true)
    try files.moveItem(at: installed, to: removed)
    model = nil
    try? files.removeItem(at: removed)
  }

  private func load(_ url: URL) throws -> MLModel {
    let configuration = MLModelConfiguration()
    configuration.computeUnits = .all
    let loaded = try MLModel(contentsOf: url, configuration: configuration)
    let description = loaded.modelDescription
    guard let input = description.inputDescriptionsByName["input"]?.multiArrayConstraint,
      input.dataType == .double, input.shape.map(\.intValue) == [3, Self.inputSide, Self.inputSide],
      description.outputDescriptionsByName["conv7"]?.type == .multiArray
    else { throw Failure.invalidModel }
    return loaded
  }

  func upscale(_ bytes: Data) throws -> Data? {
    guard !bytes.isEmpty, bytes.count <= Self.maximumInputBytes, let installed, isInstalled,
      let input = Self.decode(bytes)
    else { return nil }
    let loaded = try model ?? load(installed)
    model = loaded
    let (width, height, rgba) = input
    let outputWidth = width * 2
    let outputHeight = height * 2
    let inputSide = Self.inputSide
    let outputSide = Self.outputSide
    let tileSide = Self.tileSide
    let tensor = try MLMultiArray(shape: [3, NSNumber(value: inputSide), NSNumber(value: inputSide)], dataType: .double)
    let features = try MLDictionaryFeatureProvider(dictionary: ["input": MLFeatureValue(multiArray: tensor)])
    let values = tensor.dataPointer.assumingMemoryBound(to: Double.self)
    let plane = inputSide * inputSide
    var output = [UInt8](repeating: 255, count: outputWidth * outputHeight * 4)
    for top in stride(from: 0, to: height, by: tileSide) {
      for left in stride(from: 0, to: width, by: tileSide) {
        // The trained network drops seven input pixels per edge. Clamp only
        // at the outside of the page; interior tiles see neighboring ink.
        for y in 0..<inputSide {
          let sourceY = min(max(top + y - Self.halo, 0), height - 1)
          for x in 0..<inputSide {
            let sourceX = min(max(left + x - Self.halo, 0), width - 1)
            let pixel = (sourceY * width + sourceX) * 4
            let index = y * inputSide + x
            values[index] = Double(rgba[pixel]) / 255
            values[plane + index] = Double(rgba[pixel + 1]) / 255
            values[plane * 2 + index] = Double(rgba[pixel + 2]) / 255
          }
        }
        try autoreleasepool {
          guard let enhanced = try loaded.prediction(from: features)
            .featureValue(for: "conv7")?.multiArrayValue,
            enhanced.dataType == .double, enhanced.count == 3 * outputSide * outputSide,
            enhanced.shape.suffix(3).map(\.intValue) == [3, outputSide, outputSide]
          else { throw Failure.unexpectedOutput }
          let pixels = enhanced.dataPointer.assumingMemoryBound(to: Double.self)
          let layout = enhanced.strides.suffix(3).map(\.intValue)
          for y in 0..<min(outputSide, (height - top) * 2) {
            for x in 0..<min(outputSide, (width - left) * 2) {
              let origin = y * layout[1] + x * layout[2]
              let destination = ((top * 2 + y) * outputWidth + left * 2 + x) * 4
              for channel in 0..<3 {
                let value = pixels[origin + channel * layout[0]]
                output[destination + channel] = Self.pixel(value)
              }
            }
          }
        }
      }
    }
    return Self.encodePNG(output, width: outputWidth, height: outputHeight)
  }

  private static func pixel(_ value: Double) -> UInt8 {
    guard value.isFinite else { return 0 }
    return UInt8((min(max(value, 0), 1) * 255).rounded())
  }

  private static func decode(_ bytes: Data) -> (Int, Int, [UInt8])? {
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(bytes as CFData, options),
      CGImageSourceGetCount(source) == 1,
      let type = CGImageSourceGetType(source) as String?,
      [UTType.jpeg.identifier, UTType.png.identifier, UTType.webP.identifier].contains(type),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...maximumSide).contains(width),
      let height = properties[kCGImagePropertyPixelHeight] as? Int, (1...maximumSide).contains(height),
      width * height <= maximumPixels,
      (properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1,
      let image = CGImageSourceCreateImageAtIndex(source, 0, options),
      image.width == width, image.height == height, image.bitsPerComponent <= 8
    else { return nil }
    var rgba = [UInt8](repeating: 0, count: width * height * 4)
    let bitmap = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    let drawn = rgba.withUnsafeMutableBytes { memory -> Bool in
      guard let context = CGContext(data: memory.baseAddress, width: width, height: height,
        bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmap)
      else { return false }
      context.setBlendMode(.copy)
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn, stride(from: 3, to: rgba.count, by: 4).allSatisfy({ rgba[$0] == 255 })
    else { return nil }
    return (width, height, rgba)
  }

  private static func encodePNG(_ pixels: [UInt8], width: Int, height: Int) -> Data? {
    let bitmap = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
    guard let provider = CGDataProvider(data: Data(pixels) as CFData),
      let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
        bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmap, provider: provider,
        decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    else { return nil }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination) ? output as Data : nil
  }
}
