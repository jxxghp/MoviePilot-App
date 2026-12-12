import CoreFoundation
import Foundation
import MoviePilotCore
import UIKit
@preconcurrency import WebKit

/// 原生 open-panel 所需的真实 input 提示；不携带文件字节或本机路径。
struct PluginHTMLFileInputContext: Equatable, Sendable {
  let nonce: String
  let accept: String
  let capture: String?
  let multiple: Bool
  let directory: Bool

  /// 只接受 tracker 从原节点读取的精确字段，空 accept 保留浏览器全类型含义。
  init(payload: [String: Any], nonce: String) throws {
    guard let accept = payload["accept"] as? String,
      let multiple = payload["multiple"] as? NSNumber,
      CFGetTypeID(multiple) == CFBooleanGetTypeID(),
      let directory = payload["directory"] as? NSNumber,
      CFGetTypeID(directory) == CFBooleanGetTypeID(),
      payload["capture"] is NSNull || payload["capture"] is String
    else { throw Failure.invalidContext }
    self.nonce = nonce
    self.accept = accept
    self.capture = payload["capture"] as? String
    self.multiple = multiple.boolValue
    self.directory = directory.boolValue
  }

  /// 内部失败只导致该 WebKit panel 取消，不能伪造一个默认全类型 chooser。
  enum Failure: Error { case invalidContext }
}

/// HTML chooser 的同步预留、精确 frame 校验与关闭归属；每个宿主绑定独立创建。
@MainActor
final class PluginHTMLFilePanelCoordinator {
  static let promptMarker = "__MP_HTML_FILE_PANEL_V1__"

  /// Pool 只允许 acquire 创建绑定，生命周期 probe/release 必须使用已经存在的协调器。
  static func promptAction(_ prompt: String, defaultText: String?) -> String? {
    guard prompt == promptMarker, let data = defaultText?.data(using: .utf8),
      data.count <= 16_384,
      let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return nil }
    return payload["action"] as? String
  }

  /// WebKit 只接受真实 URL 或取消，错误保持独立终态供原生证据观察。
  enum Outcome {
    case selected([URL])
    case cancelled
    case failed(any Error)
  }

  /// 测试只替换 UIKit/provider 边界，仍经过正式租约和 WebKit 元素关联。
  struct Environment {
    let present: (PluginHTMLFileInputContext, @escaping (Outcome) -> Void) -> Void
    let close: (@escaping () -> Void) -> Void

    /// 注入系统 UI 边界；close 回调必须等权限与实际 dismissal 完成。
    init(
      present: @escaping (PluginHTMLFileInputContext, @escaping (Outcome) -> Void) -> Void,
      close: @escaping (@escaping () -> Void) -> Void
    ) {
      self.present = present
      self.close = close
    }
  }

  /// 同一 nonce 只附着一个真实 panel，旧脚本 release 不能释放已经呈现的请求。
  private struct Request {
    let nonce: String
    let lease: PluginDeviceInteractionCoordinator.Lease
    let frame: WKFrameInfo
    var attached = false
    var closing = false
    var completion: (([URL]?) -> Void)?
  }

  private weak var webView: WKWebView?
  private let interactions: PluginDeviceInteractionCoordinator
  private let environment: Environment
  private let allowsFrame: (WKFrameInfo) -> Bool
  private let onBusy: () -> Void
  private let onFailure: (any Error) -> Void
  private let owner = UUID()
  private var request: Request?
  private var resolutionTask: Task<Void, Never>?
  private var ownerProbeTask: Task<Void, Never>?
  private var disposed = false

  /// 默认只允许受控 mp-plugin://shell；实验可显式允许自己的无凭据测试 frame。
  init(
    webView: WKWebView,
    interactions: PluginDeviceInteractionCoordinator = .shared,
    environment: Environment,
    onBusy: @escaping () -> Void = {},
    onFailure: @escaping (any Error) -> Void = { _ in },
    allowsFrame: @escaping (WKFrameInfo) -> Bool = {
      $0.securityOrigin.protocol.lowercased() == PluginShellSchemeHandler.scheme
        && $0.securityOrigin.host.lowercased() == PluginShellSchemeHandler.host
    }
  ) {
    self.webView = webView
    self.interactions = interactions
    self.environment = environment
    self.onBusy = onBusy
    self.onFailure = onFailure
    self.allowsFrame = allowsFrame
  }

  /// 同步 prompt 回包保留原用户激活；低版本继续默认 WebKit 行为，不声称完整互斥。
  func handlePrompt(_ prompt: String, defaultText: String?, frame: WKFrameInfo) -> String? {
    guard prompt == Self.promptMarker else { return nil }
    guard #available(iOS 18.4, *), !disposed, allowsFrame(frame),
      let data = defaultText?.data(using: .utf8), data.count <= 16_384,
      let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let action = payload["action"] as? String
    else { return response("unsupported") }
    if action == "probe" {
      // DOM 生命周期只能要求复核；原生重新读取当前 owner 的 nonce 后才决定是否取消。
      probeOwnerLiveness()
      return response("probing")
    }
    if action == "acquire" {
      guard (try? PluginHTMLFileInputContext(payload: payload, nonce: "")) != nil else {
        return response("invalid")
      }
      guard request == nil, let lease = interactions.acquire(owner: owner, kind: "html-file") else {
        onBusy()
        return response("busy")
      }
      let nonce = UUID().uuidString
      request = Request(nonce: nonce, lease: lease, frame: frame)
      return response("reserved", nonce: nonce)
    }
    guard action == "release", let nonce = payload["nonce"] as? String else {
      return response("invalid")
    }
    guard let current = request, current.nonce == nonce, !current.attached, !current.closing else {
      return response("stale")
    }
    interactions.release(current.lease)
    request = nil
    finishTracker(nonce, frame: current.frame) {}
    return response("released")
  }

  /// 在目标 frame 中实际读取 nonce；hash 豁免资格由真实导航类型与 HTTP 方法共同决定。
  func prepareForFrameNavigation(
    _ frame: WKFrameInfo, to destination: URL, allowsFragmentOnly: Bool
  ) async {
    guard !Task.isCancelled, !disposed, allowsFrame(frame), let current = request,
      isActive(current.nonce),
      let webView
    else { return }
    do {
      let result = try await webView.callAsyncJavaScript(
        """
        return {
          context: window.__mpHTMLFileInputTracker?.context(nonce) ?? null,
          href: location.href
        };
        """, arguments: ["nonce": current.nonce], in: frame, contentWorld: .page)
      guard !Task.isCancelled, isActive(current.nonce), request?.lease == current.lease,
        let payload = result as? [String: Any],
        let context = payload["context"] as? [String: Any],
        context["nonce"] as? String == current.nonce,
        let href = payload["href"] as? String, let source = URL(string: href)
      else { return }
      var previous = URLComponents(url: source, resolvingAgainstBaseURL: false)
      var next = URLComponents(url: destination, resolvingAgainstBaseURL: false)
      let fragmentChanged = previous?.fragment != next?.fragment
      previous?.fragment = nil
      next?.fragment = nil
      if allowsFragmentOnly, fragmentChanged, let previousURL = previous?.url,
        previousURL == next?.url
      {
        return
      }
      close(current.nonce, urls: nil)
    } catch {
      // 目标可能只是已经消失的旁支，不能据此关闭 owner；再核对保存的 owner frame。
      guard !Task.isCancelled, isActive(current.nonce), request?.lease == current.lease else {
        return
      }
      probeOwnerLiveness()
    }
  }

  /// iframe load/移除只触发精确 owner 检查，旧 probe 不得操作新请求或提前释放物理租约。
  private func probeOwnerLiveness() {
    guard let current = request, isActive(current.nonce), let webView else { return }
    ownerProbeTask?.cancel()
    ownerProbeTask = Task { @MainActor [weak self, weak webView] in
      guard let self, let webView else { return }
      do {
        let result = try await webView.callAsyncJavaScript(
          "return window.__mpHTMLFileInputTracker?.context(nonce) ?? null;",
          arguments: ["nonce": current.nonce], in: current.frame, contentWorld: .page)
        guard !Task.isCancelled, self.isActive(current.nonce),
          self.request?.lease == current.lease
        else { return }
        if let context = result as? [String: Any], context["nonce"] as? String == current.nonce {
          return
        }
        self.close(current.nonce, urls: nil)
      } catch {
        guard !Task.isCancelled, self.isActive(current.nonce),
          self.request?.lease == current.lease,
          let failure = error as? WKError, failure.code == .javaScriptInvalidFrameTarget
        else {
          // 未知 JS/进程错误不等于窗口已关闭；保留占用，交给原生关闭或宿主失效链处理。
          return
        }
        self.close(current.nonce, urls: nil)
      }
    }
  }

  /// 只有原生 callback 的权威 frame 能取回 nonce 对应的原 input，再让 WebKit 建 FileList。
  @available(iOS 18.4, *)
  func openPanel(
    parameters: WKOpenPanelParameters, frame: WKFrameInfo,
    completion: @escaping ([URL]?) -> Void
  ) {
    guard !disposed, allowsFrame(frame), var current = request,
      !current.attached, !current.closing, interactions.owns(current.lease),
      let webView
    else {
      completion(nil)
      return
    }
    current.attached = true
    current.completion = completion
    request = current
    let nonce = current.nonce
    resolutionTask = Task { @MainActor [weak self, weak webView] in
      guard let self, let webView else { return }
      do {
        let result = try await webView.callAsyncJavaScript(
          "return window.__mpHTMLFileInputTracker?.context(nonce) ?? null;",
          arguments: ["nonce": nonce], in: frame, contentWorld: .page)
        guard self.isActive(nonce), !Task.isCancelled else { return }
        guard let payload = result as? [String: Any], payload["nonce"] as? String == nonce else {
          throw PluginHTMLFileInputContext.Failure.invalidContext
        }
        let context = try PluginHTMLFileInputContext(payload: payload, nonce: nonce)
        guard context.multiple == parameters.allowsMultipleSelection,
          context.directory == parameters.allowsDirectories
        else { throw PluginHTMLFileInputContext.Failure.invalidContext }
        self.environment.present(context) { [weak self] outcome in
          self?.receive(nonce, outcome: outcome)
        }
      } catch {
        guard self.isActive(nonce) else { return }
        self.receive(nonce, outcome: .failed(error))
      }
    }
  }

  /// 宿主释放立即撤销旧 WebKit 回调权；资源门仍等待自有 driver 的关闭确认。
  func cleanup() {
    disposed = true
    resolutionTask?.cancel()
    resolutionTask = nil
    ownerProbeTask?.cancel()
    ownerProbeTask = nil
    guard var current = request else { return }
    current.completion?(nil)
    current.completion = nil
    request = current
    close(current.nonce, urls: nil)
  }

  /// 重复结果与旧 nonce 不影响当前请求。
  private func receive(_ nonce: String, outcome: Outcome) {
    guard isActive(nonce) else { return }
    switch outcome {
    case .selected(let urls): close(nonce, urls: urls.isEmpty ? nil : urls)
    case .cancelled: close(nonce, urls: nil)
    case .failed(let error):
      onFailure(error)
      close(nonce, urls: nil)
    }
  }

  /// UIKit/权限关闭确认后才完成原 panel 并释放租约。
  private func close(_ nonce: String, urls: [URL]?) {
    guard let current = request, current.nonce == nonce, !current.closing else { return }
    request?.closing = true
    resolutionTask?.cancel()
    resolutionTask = nil
    ownerProbeTask?.cancel()
    ownerProbeTask = nil
    environment.close { [self] in
      guard let finished = request, finished.nonce == nonce else { return }
      finishTracker(nonce, frame: finished.frame) { [self] in
        guard let finished = request, finished.nonce == nonce else { return }
        request = nil
        finished.completion?(disposed ? nil : urls)
        interactions.release(finished.lease)
      }
    }
  }

  /// 清除已关闭请求的原节点引用，其他 frame 或后续 nonce 不受影响。
  private func finishTracker(_ nonce: String, frame: WKFrameInfo, completion: @escaping () -> Void)
  {
    guard let webView else {
      completion()
      return
    }
    webView.callAsyncJavaScript(
      "window.__mpHTMLFileInputTracker?.finish(nonce);",
      arguments: ["nonce": nonce], in: frame, in: .page
    ) { _ in completion() }
  }

  /// 每个异步边界同时验证逻辑终态和物理资源身份。
  private func isActive(_ nonce: String) -> Bool {
    guard let current = request else { return false }
    return !disposed && current.nonce == nonce && !current.closing
      && interactions.owns(current.lease)
  }

  /// 只回传协议状态和随机身份，不暴露 input 内容或本机 URL。
  private func response(_ status: String, nonce: String? = nil) -> String {
    var payload = ["status": status]
    if let nonce { payload["nonce"] = nonce }
    let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{\"status\":\"invalid\"}"
  }
}
