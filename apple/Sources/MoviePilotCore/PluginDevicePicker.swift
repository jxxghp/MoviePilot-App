import CoreFoundation
import Foundation
import UniformTypeIdentifiers

/// 文件选择失败保留参数、权限、读取和生命周期的不同原因，不能伪装成用户取消。
public struct PluginDevicePickerFailure: Error, Equatable, Sendable {
  public let code: String
  public let status: Int
  public let message: String

  /// 创建可直接交给设备桥的错误。
  public init(_ code: String, _ status: Int = 500, _ message: String) {
    self.code = code
    self.status = status
    self.message = message
  }
}

/// 系统驱动和回归共用的严格请求模型；数量是结果上限，文件选择没有隐式数量上限。
public struct PluginDevicePickerOptions: Equatable, Sendable {
  public let isMedia: Bool
  public let source: String
  public let mediaType: String
  public let multiple: Bool
  public let maxCount: Int?
  public let includeBase64: Bool
  public let accept: [String]

  /// 校验传输元数据及所有业务参数，任何错误均在打开系统界面前拒绝。
  public init(payload: [String: Any], requestID: String, isMedia: Bool) throws {
    let allowed: Set<String> =
      isMedia
      ? ["requestId", "source", "mediaType", "multiple", "maxCount", "includeBase64"]
      : ["requestId", "accept", "multiple", "includeBase64"]
    guard Set(payload.keys).isSubset(of: allowed) else {
      throw PluginDevicePickerFailure("INVALID_REQUEST", 400, "选择器包含未知参数")
    }
    if let metadata = payload["requestId"] {
      guard let value = metadata as? String, !value.isEmpty, value.utf8.count <= 128,
        value.utf8.allSatisfy({ (33...126).contains($0) }), value == requestID
      else {
        throw PluginDevicePickerFailure("INVALID_REQUEST", 400, "选择器请求标识不匹配")
      }
    }
    self.isMedia = isMedia
    source = try Self.string(
      payload, key: "source", fallback: "library", values: ["camera", "library"])
    mediaType = try Self.string(
      payload, key: "mediaType", fallback: "image", values: ["image", "video", "any"])
    multiple = try Self.boolean(payload, key: "multiple", fallback: false)
    includeBase64 = try Self.boolean(payload, key: "includeBase64", fallback: true)
    if let raw = payload["maxCount"] {
      guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
        value.doubleValue.isFinite, value.doubleValue.rounded(.towardZero) == value.doubleValue,
        (1...20).contains(value.doubleValue)
      else { throw PluginDevicePickerFailure("INVALID_REQUEST", 400, "maxCount 必须为 1 至 20 的整数") }
      maxCount = multiple ? value.intValue : 1
    } else {
      maxCount = isMedia ? (multiple ? 9 : 1) : (multiple ? nil : 1)
    }
    if let raw = payload["accept"] {
      guard let items = raw as? [String] else {
        throw PluginDevicePickerFailure("INVALID_REQUEST", 400, "accept 必须为字符串数组")
      }
      accept = try items.map { item in
        let value = item.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pattern =
          #"^(\.[a-z0-9][a-z0-9._+\-]*|\*/\*|[a-z0-9!#$%&'+.^_`|~\-]+/(?:\*|[a-z0-9!#$%&'+.^_`|~\-]+))$"#
        guard value.range(of: pattern, options: .regularExpression) != nil else {
          throw PluginDevicePickerFailure("INVALID_REQUEST", 400, "accept 必须为 MIME、MIME 通配符或扩展名")
        }
        return value
      }
    } else {
      accept = []
    }
  }

  /// 返回系统选择顺序中的稳定前缀，必须在读取文件前调用。
  public func selectedPrefix<T>(_ selections: [T]) -> ArraySlice<T> {
    selections.prefix(source == "camera" ? 1 : (maxCount ?? selections.count))
  }

  /// 精确 MIME 使用具体 UTType；未知但合法的格式不能放宽为任意文件。
  public func documentTypes() throws -> [UTType] {
    if accept.isEmpty || accept.contains("*/*") { return [.item] }
    return try accept.map { value in
      let type: UTType?
      if value.hasPrefix(".") {
        type = UTType(filenameExtension: String(value.dropFirst()))
      } else if value == "image/*" {
        type = .image
      } else if value == "video/*" {
        type = .movie
      } else if value == "audio/*" {
        type = .audio
      } else if value == "text/*" {
        type = .text
      } else if value.hasSuffix("/*") {
        type = .item
      } else {
        type = UTType(mimeType: value)
      }
      if value.hasPrefix("."), type == nil || type?.isDynamic == true { return .item }
      guard let type, !type.isDynamic else {
        throw PluginDevicePickerFailure("UNSUPPORTED_PARAMETER", 400, "系统无法表达 accept 中的类型：\(value)")
      }
      return type
    }
  }

  /// 实际表示必须满足媒体类型和文件过滤；提供者类型与扩展名已知冲突时拒绝。
  public func validate(name: String, mimeType: String) throws {
    let actual = mimeType.lowercased()
    if isMedia && !(actual.hasPrefix("image/") || actual.hasPrefix("video/")) {
      throw PluginDevicePickerFailure("TYPE_MISMATCH", 400, "选择结果不是可识别的图片或视频")
    }
    if isMedia && mediaType != "any" && !actual.hasPrefix("\(mediaType)/") {
      throw PluginDevicePickerFailure("TYPE_MISMATCH", 400, "选择结果不符合媒体类型")
    }
    let ext = (name as NSString).pathExtension.lowercased()
    if let extensionType = UTType(filenameExtension: ext),
      let actualType = UTType(mimeType: actual), !extensionType.isDynamic, !actualType.isDynamic,
      actual != "application/octet-stream",
      !extensionType.conforms(to: actualType), !actualType.conforms(to: extensionType)
    {
      throw PluginDevicePickerFailure("TYPE_MISMATCH", 400, "文件名称与系统报告的类型不一致")
    }
    guard
      accept.isEmpty
        || accept.contains(where: { filter in
          if filter == "*/*" { return true }
          if filter.hasPrefix(".") { return name.lowercased().hasSuffix(filter) }
          if filter.hasSuffix("/*") { return actual.hasPrefix(String(filter.dropLast())) }
          return actual == filter
        })
    else { throw PluginDevicePickerFailure("TYPE_MISMATCH", 400, "选择结果不符合 accept 过滤条件") }
  }

  /// 相机模式来自请求本身；不能把 video/any 静默转成只拍图片。
  public func cameraTypes(available: [String]) throws -> [String] {
    let requested =
      mediaType == "any"
      ? [UTType.image.identifier, UTType.movie.identifier]
      : [mediaType == "video" ? UTType.movie.identifier : UTType.image.identifier]
    guard requested.allSatisfy(available.contains) else {
      throw PluginDevicePickerFailure("UNSUPPORTED_PARAMETER", 400, "相机不支持请求的拍摄类型")
    }
    return requested
  }

  /// 严格读取枚举值，不把未知值静默回退为相册或图片。
  private static func string(
    _ payload: [String: Any], key: String, fallback: String, values: Set<String>
  ) throws -> String {
    guard let raw = payload[key] else { return fallback }
    guard let value = raw as? String, values.contains(value) else {
      throw PluginDevicePickerFailure("INVALID_REQUEST", 400, "\(key) 参数无效")
    }
    return value
  }

  /// JSON 数字不能通过 NSNumber 的隐式转换冒充布尔参数。
  private static func boolean(_ payload: [String: Any], key: String, fallback: Bool) throws -> Bool
  {
    guard let raw = payload[key] else { return fallback }
    guard let value = raw as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else {
      throw PluginDevicePickerFailure("INVALID_REQUEST", 400, "\(key) 必须为布尔值")
    }
    return value.boolValue
  }
}

/// 完整且可发送的选择结果；绝不以 truncated 表示未完整读取的成功。
public struct PluginDevicePickedFile: Equatable, Sendable {
  public let name: String
  public let mimeType: String
  public let sizeBytes: Int
  public let base64: String?

  /// 以实际编码表示构造桥接结果。
  public var bridgePayload: [String: Any] {
    var result: [String: Any] = [
      "name": name, "mimeType": mimeType, "sizeBytes": sizeBytes, "truncated": false,
    ]
    if let base64 { result["base64"] = base64 }
    return result
  }
}

/// 系统回调和主机测试执行同一个有界读取器，元数据模式完全不打开内容流。
public enum PluginDevicePickerReader {
  public static let maxBase64Bytes = 15 * 1024 * 1024

  /// 按系统元数据确定实际类型并读取文件；调用端负责安全作用域与临时 URL 生命周期。
  public static func read(
    url: URL, options: PluginDevicePickerOptions, providerType: String? = nil, name: String? = nil
  ) throws -> PluginDevicePickedFile {
    do {
      let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
      guard attributes[.type] as? FileAttributeType == .typeRegular,
        let size = attributes[.size] as? NSNumber, size.int64Value >= 0,
        size.uint64Value <= UInt64(Int.max)
      else { throw PluginDevicePickerFailure("READ_FAILED", 500, "无法获取所选文件大小") }
      let actualName = name ?? url.lastPathComponent
      let values = try url.resourceValues(forKeys: [.contentTypeKey])
      let suppliedType = providerType.flatMap(UTType.init)
      let abstractTypes: Set<UTType> = [.item, .content, .data, .image, .movie, .video, .audio]
      let reported =
        suppliedType.flatMap { abstractTypes.contains($0) ? nil : $0 } ?? values.contentType
      let extensionType = UTType(filenameExtension: url.pathExtension)
      let preferredMIME = reported?.preferredMIMEType
      let mime =
        preferredMIME.flatMap { $0 == "application/octet-stream" ? nil : $0 }
        ?? extensionType?.preferredMIMEType ?? "application/octet-stream"
      return try read(
        name: actualName, mimeType: mime, sizeBytes: size.intValue, options: options,
        open: {
          let handle = try FileHandle(forReadingFrom: url)
          return (read: { try handle.read(upToCount: $0) ?? Data() }, close: { try handle.close() })
        })
    } catch let failure as PluginDevicePickerFailure { throw failure } catch {
      throw PluginDevicePickerFailure("READ_FAILED", 500, error.localizedDescription)
    }
  }

  /// 可注入内容流边界用于验证短读和关闭；实际文件路径同样经过此实现。
  public static func read(
    name: String, mimeType: String, sizeBytes: Int, options: PluginDevicePickerOptions,
    open: () throws -> (read: (Int) throws -> Data, close: () throws -> Void)
  ) throws -> PluginDevicePickedFile {
    guard sizeBytes >= 0 else { throw PluginDevicePickerFailure("READ_FAILED", 500, "无法获取所选文件大小") }
    try options.validate(name: name, mimeType: mimeType)
    if !options.includeBase64 {
      return PluginDevicePickedFile(
        name: name, mimeType: mimeType, sizeBytes: sizeBytes, base64: nil)
    }
    guard sizeBytes <= maxBase64Bytes else {
      throw PluginDevicePickerFailure("FILE_TOO_LARGE", 413, "所选文件超过 15 MiB，可使用元数据模式")
    }
    do {
      let stream = try open()
      var closed = false
      defer { if !closed { try? stream.close() } }
      var bytes = Data()
      while true {
        let chunk = try stream.read(min(64 * 1024, maxBase64Bytes + 1 - bytes.count))
        if chunk.isEmpty { break }
        bytes.append(chunk)
        guard bytes.count <= maxBase64Bytes else {
          throw PluginDevicePickerFailure("FILE_TOO_LARGE", 413, "所选文件超过 15 MiB")
        }
      }
      guard bytes.count == sizeBytes else {
        throw PluginDevicePickerFailure("READ_FAILED", 500, "文件大小在读取期间变化或内容不完整")
      }
      closed = true
      try stream.close()
      return PluginDevicePickedFile(
        name: name, mimeType: mimeType, sizeBytes: bytes.count, base64: bytes.base64EncodedString())
    } catch let failure as PluginDevicePickerFailure { throw failure } catch {
      throw PluginDevicePickerFailure("READ_FAILED", 500, error.localizedDescription)
    }
  }

  /// 相机硬件和用户授权分别校验，授权拒绝不永久移除硬件能力。
  @MainActor
  public static func requireCamera(available: Bool, requestPermission: () async -> Bool)
    async throws
  {
    guard available else { throw PluginDevicePickerFailure("UNSUPPORTED", 400, "当前设备不支持相机拍摄") }
    guard await requestPermission() else {
      throw PluginDevicePickerFailure("PERMISSION_DENIED", 403, "未获得相机权限")
    }
  }

  /// 所有驱动共用的结算形状；空选择成功与部分读取成功都不能悄悄通过。
  public static func completion(
    files: [PluginDevicePickedFile], cancelled: Bool = false,
    failure: PluginDevicePickerFailure? = nil
  ) throws -> [String: Any] {
    if let failure { throw failure }
    if cancelled {
      guard files.isEmpty else {
        throw PluginDevicePickerFailure("PICKER_FAILED", 500, "取消事件包含矛盾的文件结果")
      }
      return ["cancelled": true, "files": []]
    }
    guard !files.isEmpty else { throw PluginDevicePickerFailure("READ_FAILED", 500, "系统没有返回所选文件") }
    return ["cancelled": false, "files": files.map(\.bridgePayload)]
  }

  /// 生成与真实设备驱动共用的能力报告，不把未授权与硬件不存在混为一谈。
  public static func capabilityReport(
    isMedia: Bool, cameraAvailable: Bool, cameraPermission: String = "undetermined"
  ) -> [String: Any] {
    var parameters = ["multiple": "supported", "includeBase64": "supported"]
    var limitations = ["BASE64_LIMIT_15_MIB"]
    if isMedia {
      parameters.merge([
        "source.library": "supported",
        "source.camera": cameraAvailable ? "supported" : "unavailable", "mediaType": "supported",
        "maxCount": "supported",
      ]) { _, new in new }
      limitations += ["SINGLE_CAPTURE", "MAX_COUNT_20"]
      if !cameraAvailable { limitations.append("CAMERA_UNAVAILABLE") }
    } else {
      parameters["accept"] = "supported"
      limitations.append("UI_MIME_PREFILTER_UNAVAILABLE_FOR_SOME_FILTERS")
    }
    if isMedia && cameraAvailable && ["denied", "restricted"].contains(cameraPermission) {
      limitations.append("CAMERA_PERMISSION_DENIED")
    }
    var report: [String: Any] = [
      "support": "partial", "parameters": parameters, "resultObservation": "direct",
      "limitations": limitations,
    ]
    if isMedia { report["permission"] = cameraAvailable ? cameraPermission : "unsupported" }
    return report
  }
}

/// 跨异步提供者回调的唯一请求所有权；锁只保护身份状态，不跨越文件 I/O。
public final class PluginDevicePickerCoordinator: @unchecked Sendable {
  /// 不可变代次绑定请求和系统控制器，不允许旧回调读取后续请求的全局 ID。
  public struct Token: Equatable, Sendable {
    public let id: UUID
    public let requestID: String
    public let options: PluginDevicePickerOptions
  }
  private let lock = NSLock()
  private var pending: Token?
  private var loading = false

  /// 创建独立于 WebView 池复用的请求协调器。
  public init() {}

  /// 保留单一请求槽位，任何第二请求都明确报忙。
  public func begin(requestID: String, options: PluginDevicePickerOptions) throws -> Token {
    lock.lock()
    defer { lock.unlock() }
    guard pending == nil else {
      throw PluginDevicePickerFailure("PICKER_BUSY", 409, "已有打开的媒体或文件选择器")
    }
    let token = Token(id: UUID(), requestID: requestID, options: options)
    pending = token
    loading = false
    return token
  }

  /// 系统回调仅可进入一次读取阶段，重复或失效回调不产生额外 I/O。
  public func beginLoading(_ token: Token) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard pending == token, !loading else { return false }
    loading = true
    return true
  }

  /// 在异步边界前后检查同一代次，不触碰后续请求。
  public func isCurrent(_ token: Token) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return pending == token
  }

  /// 原子释放且仅结算匹配的请求一次。
  public func finish(_ token: Token) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard pending == token else { return false }
    pending = nil
    loading = false
    return true
  }

  /// 宿主卸载撤销旧请求并返回其身份，用于发送 HOST_DISPOSED。
  public func dispose() -> Token? {
    lock.lock()
    defer { lock.unlock() }
    let old = pending
    pending = nil
    loading = false
    return old
  }
}
