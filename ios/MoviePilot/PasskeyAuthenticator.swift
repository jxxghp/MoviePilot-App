import AuthenticationServices
import MoviePilotCore
import MoviePilotSession
import UIKit

/// 系统认证窗口独属于当前登录事务，完成、取消和过期都只交付一次结果。
@MainActor
final class PasskeyAuthenticator: NSObject, ASWebAuthenticationPresentationContextProviding {
  private let anchor: ASPresentationAnchor?
  private var session: ASWebAuthenticationSession?
  private var continuation: CheckedContinuation<URL, Error>?
  private var expiry: Task<Void, Never>?
  private var started = false

  /// 使用发起登录的当前前台窗口，避免多场景下把验证提示显示到另一个实例。
  init(anchor: ASPresentationAnchor? = nil) {
    self.anchor = anchor
  }

  /// 明确点击后打开临时系统认证会话，页面载入后自动申请一次通行密钥。
  func authenticate(url: URL) async throws -> URL {
    guard !started else { throw PasskeyFailure.invalid }
    started = true
    return try await withTaskCancellationHandler {
      try Task.checkCancellation()
      return try await withCheckedThrowingContinuation { continuation in
        self.continuation = continuation
        let completion: ASWebAuthenticationSession.CompletionHandler = {
          [weak self] callback, error in
          Task { @MainActor in
            guard let self else { return }
            if let error {
              let failure: PasskeyFailure =
                (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                ? .canceled : .failed
              self.finish(.failure(failure))
            } else if let callback {
              self.finish(.success(callback))
            } else {
              self.finish(.failure(PasskeyFailure.invalid))
            }
          }
        }
        let session: ASWebAuthenticationSession
        if #available(iOS 17.4, *) {
          session = ASWebAuthenticationSession(
            url: url, callback: .customScheme("moviepilot"), completionHandler: completion)
        } else {
          session = ASWebAuthenticationSession(
            url: url, callbackURLScheme: "moviepilot", completionHandler: completion)
        }
        session.prefersEphemeralWebBrowserSession = true
        session.presentationContextProvider = self
        self.session = session
        expiry = Task { [weak self] in
          do { try await Task.sleep(for: .seconds(120)) } catch { return }
          self?.finish(.failure(PasskeyFailure.expired))
        }
        if !session.start() { finish(.failure(PasskeyFailure.failed)) }
      }
    } onCancel: {
      Task { @MainActor [weak self] in self?.cancel() }
    }
  }

  /// 离开或切换实例时关闭系统窗口，并解除挂起的登录任务。
  func cancel() { finish(.failure(PasskeyFailure.canceled)) }

  /// 系统提示绑定原生登录所在的实际前台窗口。
  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    if let anchor { return anchor }
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let active = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    if let keyWindow = active?.windows.first(where: \.isKeyWindow) ?? active?.windows.first {
      return keyWindow
    }
    if let active {
      return ASPresentationAnchor(windowScene: active)
    }
    return ASPresentationAnchor()
  }

  /// 先封闭 continuation 再关闭窗口，忽略系统取消回调和任务取消的竞态。
  private func finish(_ result: Result<URL, Error>) {
    guard let continuation else { return }
    self.continuation = nil
    expiry?.cancel()
    expiry = nil
    session?.cancel()
    session = nil
    continuation.resume(with: result)
  }
}

/// 直接调用 iOS 系统平台认证器，返回后端可验证的标准 WebAuthn 断言 JSON，不创建浏览器会话。
@MainActor
final class NativePasskeyAuthenticator: NSObject, ASAuthorizationControllerDelegate,
  ASAuthorizationControllerPresentationContextProviding
{
  private let anchor: ASPresentationAnchor?
  private var controller: ASAuthorizationController?
  private var continuation: CheckedContinuation<Data, Error>?
  private var expiry: Task<Void, Never>?
  private var started = false
  private var expectsRegistration = false

  /// 正式发行默认声明原生能力，最终签名与域名关联由发行包校验和系统认证器共同核验。
  static var isAvailable: Bool {
    NativePasskeyBuildPolicy.isEnabled(info: Bundle.main.infoDictionary)
  }

  /// 使用发起登录的前台窗口承载系统认证提示，避免多实例切换时串到其它场景。
  init(anchor: ASPresentationAnchor? = nil) {
    self.anchor = anchor
  }

  /// 将一次性后端 challenge 交给 iOS 平台凭据提供器，并只交付一次断言结果。
  func authenticate(request: NativePasskeyRequest) async throws -> Data {
    guard Self.isAvailable else { throw PasskeyFailure.unsupported }
    let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(
      relyingPartyIdentifier: request.relyingPartyIdentifier)
    let assertion = provider.createCredentialAssertionRequest(challenge: request.challenge)
    assertion.userVerificationPreference = .required
    assertion.allowedCredentials = request.allowedCredentialIDs.map {
      ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0)
    }
    return try await perform(assertion, timeout: request.timeout)
  }

  /// 在当前已登录实例内注册平台通行密钥；不向系统认证器传入实例 token。
  func register(request: NativePasskeyRequest) async throws -> Data {
    guard Self.isAvailable else { throw PasskeyFailure.unsupported }
    guard let userID = request.registrationUserID, let name = request.registrationUserName else {
      throw PasskeyFailure.invalid
    }
    let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(
      relyingPartyIdentifier: request.relyingPartyIdentifier)
    let registration = provider.createCredentialRegistrationRequest(
      challenge: request.challenge, name: name, userID: userID)
    registration.displayName = request.registrationDisplayName
    registration.userVerificationPreference = .required
    registration.attestationPreference = .none
    if #available(iOS 17.4, *) {
      registration.excludedCredentials = request.excludedCredentialIDs.map {
        ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0)
      }
    } else if !request.excludedCredentialIDs.isEmpty {
      throw PasskeyFailure.unsupported
    }
    expectsRegistration = true
    return try await perform(registration, timeout: request.timeout)
  }

  /// 使用同一取消和超时生命周期执行一次系统授权，不能重复调起或交付迟到结果。
  private func perform(_ request: ASAuthorizationRequest, timeout: TimeInterval) async throws
    -> Data
  {
    guard !started else { throw PasskeyFailure.invalid }
    started = true
    return try await withTaskCancellationHandler {
      try Task.checkCancellation()
      return try await withCheckedThrowingContinuation { continuation in
        self.continuation = continuation
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        self.controller = controller
        self.expiry = Task { [weak self] in
          do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
          self?.finish(.failure(PasskeyFailure.expired))
        }
        controller.performRequests()
      }
    } onCancel: {
      Task { @MainActor [weak self] in self?.cancel() }
    }
  }

  /// 离开或切换实例时取消系统认证器，阻止旧挑战继续向当前会话写入。
  func cancel() {
    if #available(iOS 16.0, *) { controller?.cancel() }
    finish(.failure(PasskeyFailure.canceled))
  }

  /// 返回当前认证控制器应使用的前台窗口。
  func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
    if let anchor { return anchor }
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let active = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    if let keyWindow = active?.windows.first(where: \.isKeyWindow) ?? active?.windows.first {
      return keyWindow
    }
    if let active { return ASPresentationAnchor(windowScene: active) }
    return ASPresentationAnchor()
  }

  /// 仅接受本次用途对应的平台公钥凭据，拒绝其它授权类型和用途互换。
  func authorizationController(
    controller: ASAuthorizationController,
    didCompleteWithAuthorization authorization: ASAuthorization
  ) {
    do {
      let credentialID: Data
      let response: [String: Any]
      if expectsRegistration,
        let registration = authorization.credential
          as? ASAuthorizationPlatformPublicKeyCredentialRegistration,
        let attestation = registration.rawAttestationObject
      {
        credentialID = registration.credentialID
        response = [
          "clientDataJSON": Self.encodeBase64URL(registration.rawClientDataJSON),
          "attestationObject": Self.encodeBase64URL(attestation),
          "transports": ["internal"],
        ]
      } else if !expectsRegistration,
        let assertion = authorization.credential
          as? ASAuthorizationPlatformPublicKeyCredentialAssertion
      {
        credentialID = assertion.credentialID
        response = [
          "clientDataJSON": Self.encodeBase64URL(assertion.rawClientDataJSON),
          "authenticatorData": Self.encodeBase64URL(assertion.rawAuthenticatorData),
          "signature": Self.encodeBase64URL(assertion.signature),
          "userHandle": assertion.userID.isEmpty
            ? NSNull() : Self.encodeBase64URL(assertion.userID),
        ]
      } else {
        throw PasskeyFailure.invalid
      }
      let id = Self.encodeBase64URL(credentialID)
      finish(
        .success(
          try JSONSerialization.data(withJSONObject: [
            "id": id, "rawId": id, "type": "public-key", "response": response,
          ])))
    } catch {
      finish(.failure(PasskeyFailure.invalid))
    }
  }

  /// 系统取消映射为可重试的通行密钥取消，不向用户展示系统错误正文。
  func authorizationController(
    controller: ASAuthorizationController, didCompleteWithError error: Error
  ) {
    if let authorizationError = error as? ASAuthorizationError,
      authorizationError.code == .canceled
    {
      finish(.failure(PasskeyFailure.canceled))
    } else {
      finish(.failure(PasskeyFailure.failed))
    }
  }

  /// 先解除 continuation 再释放认证控制器，处理回调、超时和取消的竞态。
  private func finish(_ result: Result<Data, Error>) {
    guard let continuation else { return }
    self.continuation = nil
    expiry?.cancel()
    expiry = nil
    controller?.cancel()
    controller = nil
    continuation.resume(with: result)
  }

  /// 生成 WebAuthn 要求的无填充 Base64URL 编码。
  private static func encodeBase64URL(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .trimmingCharacters(in: CharacterSet(charactersIn: "="))
  }
}
