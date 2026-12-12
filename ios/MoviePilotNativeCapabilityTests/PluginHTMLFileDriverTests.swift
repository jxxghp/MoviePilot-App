import Foundation
import UIKit
import UniformTypeIdentifiers
import XCTest

@testable import MoviePilot

/// 原生 URL 边界的文件保真回归，不启动真实相机或系统文件选择器。
final class PluginHTMLFileDriverTests: XCTestCase {
  /// 真 driver 在 Task 尚未开始时清理不会再申请权限，麦克风已开始时则等待实际返回。
  @MainActor
  func testCameraPermissionCleanupWaitsForActualMicrophoneReturn() async throws {
    let scene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    let presenter = UIViewController()
    window.rootViewController = presenter
    window.isHidden = false
    defer {
      window.isHidden = true
      window.rootViewController = nil
    }
    let context = try PluginHTMLFileInputContext(
      payload: [
        "accept": "video/*", "capture": "environment", "multiple": false, "directory": false,
      ], nonce: "permissions")
    var cameraCalls = 0
    var microphoneCalls = 0
    let beforeStartClosed = expectation(description: "cancelled-before-system-prompt")
    let cancelled = PluginHTMLFilePanelDriver(
      cameraAccess: .init(
        available: { true }, mediaTypes: { [UTType.movie.identifier] },
        authorizeCamera: {
          cameraCalls += 1
          return true
        },
        authorizeMicrophone: {
          microphoneCalls += 1
          return true
        }
      ), presentationSource: { presenter })
    cancelled.present(context) { _ in XCTFail("取消的请求不能回传选择结果") }
    cancelled.close { beforeStartClosed.fulfill() }
    await fulfillment(of: [beforeStartClosed], timeout: 2)
    XCTAssertEqual(cameraCalls, 0)
    XCTAssertEqual(microphoneCalls, 0)

    let microphoneStarted = expectation(description: "actual-driver-microphone-boundary")
    var microphone: CheckedContinuation<Bool, Never>?
    var closed = false
    var outcomes = 0
    let active = PluginHTMLFilePanelDriver(
      cameraAccess: .init(
        available: { true }, mediaTypes: { [UTType.movie.identifier] },
        authorizeCamera: {
          cameraCalls += 1
          return true
        },
        authorizeMicrophone: {
          microphoneCalls += 1
          return await withCheckedContinuation { continuation in
            microphone = continuation
            microphoneStarted.fulfill()
          }
        }
      ), presentationSource: { presenter })
    active.present(context) { _ in outcomes += 1 }
    await fulfillment(of: [microphoneStarted], timeout: 2)
    active.close { closed = true }
    XCTAssertFalse(closed)
    microphone?.resume(returning: true)
    microphone = nil
    for _ in 0..<100 { await Task.yield() }
    XCTAssertTrue(closed)
    XCTAssertEqual(outcomes, 0)
    XCTAssertEqual(cameraCalls, 1)
    XCTAssertEqual(microphoneCalls, 1)
    XCTAssertNil(presenter.presentedViewController)

    let denied = PluginHTMLFilePanelDriver(
      cameraAccess: .init(
        available: { true }, mediaTypes: { [UTType.movie.identifier] },
        authorizeCamera: { true }, authorizeMicrophone: { false }
      ), presentationSource: { presenter })
    let failure = expectation(description: "microphone-denied-is-failure")
    denied.present(context) { outcome in
      guard case .failed(let error) = outcome else {
        XCTFail("拒绝权限不能伪装为取消")
        return
      }
      XCTAssertEqual(error as? PluginHTMLFileURLStore.Failure, .permissionDenied)
      failure.fulfill()
    }
    await fulfillment(of: [failure], timeout: 2)
    denied.close {}
  }

  /// 内部元数据必须保留 JSON 布尔类型，数值 0/1 不能伪装开关。
  func testContextRejectsNumericBooleans() throws {
    let valid: [String: Any] = [
      "accept": " .PdF, image/png ", "capture": NSNull(), "multiple": true, "directory": false,
    ]
    XCTAssertEqual(
      try PluginHTMLFileInputContext(payload: valid, nonce: "owner").accept, " .PdF, image/png ")
    for name in ["multiple", "directory"] {
      var malformed = valid
      malformed[name] = 1
      XCTAssertThrowsError(try PluginHTMLFileInputContext(payload: malformed, nonce: "owner"))
    }
  }

  /// 文档过滤保留精确 MIME/扩展组合，未知提示不吞掉原来可浏览的文件。
  func testAcceptAndDirectoryOptionsPreserveHints() throws {
    /// 以真实 JSON 字段构造选项，避免绕过上下文校验。
    func options(_ accept: String, directory: Bool = false) throws -> PluginHTMLFilePanelOptions {
      PluginHTMLFilePanelOptions(
        context: try .init(
          payload: [
            "accept": accept, "capture": "environment", "multiple": true, "directory": directory,
          ], nonce: "owner"))
    }
    let exact = try options(".pdf,image/png")
    XCTAssertEqual(exact.contentTypes, [.pdf, .png])
    XCTAssertTrue(exact.allowsImages)
    XCTAssertFalse(exact.allowsMovies)
    XCTAssertEqual(exact.context.capture, "environment")
    XCTAssertTrue(exact.context.multiple)
    let wildcard = try options("video/*")
    XCTAssertEqual(wildcard.contentTypes, [.movie])
    XCTAssertFalse(wildcard.allowsImages)
    XCTAssertTrue(wildcard.allowsMovies)
    let unknown = try options("malformed")
    XCTAssertEqual(unknown.contentTypes, [.item])
    XCTAssertTrue(unknown.hasUnknownAccept)
    XCTAssertEqual(try options(".txt", directory: true).contentTypes, [.folder])
  }

  /// 超过桥上限的 MOV 与零字节保留实际磁盘内容，文档 URL 不改写。
  func testProviderCopyPreservesLargeMOVAndZeroBytes() throws {
    let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    let directory = caches.appendingPathComponent("MoviePilotHTMLDriverTests-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = PluginHTMLFileURLStore(root: directory.appendingPathComponent("owned"))
    let movie = directory.appendingPathComponent("真实 录像.MOV")
    let zero = directory.appendingPathComponent("零字节.txt")
    let count = 16 * 1024 * 1024 + 17
    var data = Data(repeating: 0x35, count: count)
    data[0] = 0xA5
    data[count - 1] = 0xFF
    try data.write(to: movie)
    try Data().write(to: zero)
    let copy = try store.copyProviderFile(movie)
    XCTAssertEqual(copy.lastPathComponent, movie.lastPathComponent)
    XCTAssertEqual(copy.pathExtension, "MOV")
    XCTAssertEqual(try copy.resourceValues(forKeys: [.fileSizeKey]).fileSize, count)
    let input = try FileHandle(forReadingFrom: copy)
    defer { try? input.close() }
    XCTAssertEqual(try input.read(upToCount: 1), Data([0xA5]))
    try input.seek(toOffset: UInt64(count - 1))
    XCTAssertEqual(try input.read(upToCount: 1), Data([0xFF]))
    let emptyCopy = try store.copyProviderFile(zero)
    XCTAssertEqual(try emptyCopy.resourceValues(forKeys: [.fileSizeKey]).fileSize, 0)
    XCTAssertEqual(try store.retainDocument(movie), movie)
    try FileManager.default.removeItem(at: movie)
    XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
  }
}
