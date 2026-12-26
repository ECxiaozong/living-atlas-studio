import Foundation
import Security

public enum ServiceError: LocalizedError {
  case address, model
  case http(Int)
  case protocolError, interrupted, emptyAnswer
  case streamError, streamQuota, streamAuth, streamRateLimit
  case keychain(OSStatus)
  case preparedProfile, outputBudget
  case truncated
  public var errorDescription: String? {
    switch self {
    case .address: return CoreL10n.Errors.请输入HTTPS服务地址
    case .preparedProfile: return CoreL10n.Errors.模型或账号已改变
    case .outputBudget: return CoreL10n.Errors.请在服务允许的范围内设置正数输出预算
    case .model: return CoreL10n.Errors.请输入服务中的模型名称
    case .http(401): return CoreL10n.Errors.服务未接受凭据
    case .http(403): return CoreL10n.Errors.当前账号无权使用这项服务
    case .http(429): return CoreL10n.Errors.服务限制了本次请求
    case .http(let code) where (500...599).contains(code):
      return CoreL10n.Errors.暂时连不上模型服务("\(code)")
    case .http(let code): return CoreL10n.Errors.请求未完成("\(code)")
    case .protocolError: return CoreL10n.Errors.服务返回的内容不符合ChatCompletion
    case .emptyAnswer: return CoreL10n.Errors.模型已结束生成
    case .streamError: return CoreL10n.Errors.模型服务在生成途中返回了错误
    case .streamQuota: return CoreL10n.Errors.模型服务报告余额或可用额度不足
    case .streamAuth: return CoreL10n.Errors.模型服务未接受本次身份验证
    case .streamRateLimit: return CoreL10n.Errors.模型服务暂时限制请求频率
    case .interrupted: return CoreL10n.Errors.连接在生成结束前中断
    case .truncated: return CoreL10n.Errors.服务提前结束了回答
    case .keychain(let status): return CoreL10n.Errors.钥匙串操作失败("\(status)")
    }
  }
}

public struct ProviderProfile: Codable, Equatable, Sendable {
  public let endpoint: URL
  /// Issued registration identifier only. OAuth credentials live in Keychain.
  public let subscriptionAccount: String?
  public let model: String
  static let responsesEndpoint = URL(string: "https://api.openai.com/v1/responses")!
  private static let cliEndpoint = URL(string: "codex-cli://local")!
  public var isCodexCLI: Bool { endpoint == Self.cliEndpoint }
  public var usesAPIKey: Bool { !isCodexCLI && subscriptionAccount == nil }
  private static let loopbackHosts: Set<String> = ["127.0.0.1", "localhost", "[::1]", "::1"]
  public var isLocalLoopback: Bool {
    usesAPIKey && Self.loopbackHosts.contains(endpoint.host?.lowercased() ?? "")
  }
  public var requiresAPIKey: Bool { usesAPIKey && !isLocalLoopback }
  public var privacyDestinationLabel: (isLocal: Bool, host: String) {
    (isLocalLoopback, isCodexCLI ? "Codex" : endpoint.host?.lowercased() ?? serviceLabel)
  }

  /// Model-name hint for OpenAI-compatible gateways, including namespaced model IDs.
  public var supportsVision: Bool {
    if isCodexCLI { return true }
    guard usesAPIKey else { return false }
    let name = model.lowercased()
    if name.contains("-vision") || name.contains("-vl") { return true }
    let families = [
      "gpt-4o", "gpt-4.1", "gpt-4.5", "gpt-5", "gemini-", "claude-3", "claude-4",
      "claude-sonnet", "claude-opus", "claude-haiku-4", "qwen2.5vl", "qvq", "glm-4v",
      "glm-4.1v", "pixtral", "llava", "minicpm-v", "internvl"
    ]
    return families.contains(where: name.contains) || name.contains(#/\bo[134]\b/#)
  }

  public init(codexModel: String) throws {
    guard !codexModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ServiceError.model }
    endpoint = Self.cliEndpoint
    subscriptionAccount = nil
    model = codexModel
  }
  public var serviceLabel: String {
    if isCodexCLI { return CoreL10n.Errors.本机CodexCLI }
    return subscriptionAccount == nil ? (endpoint.host ?? endpoint.absoluteString) : CoreL10n.Errors.ChatGPT套餐
  }
  public init(subscriptionAccount account: String, model: String) throws {
    guard !account.isEmpty, !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw ServiceError.model
    }
    endpoint = Self.responsesEndpoint
    subscriptionAccount = account
    self.model = model
  }
  public init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    if let account = try fields.decodeIfPresent(String.self, forKey: .subscriptionAccount) {
      try self.init(subscriptionAccount: account, model: fields.decode(String.self, forKey: .model))
      return
    }
    if try fields.decode(URL.self, forKey: .endpoint) == Self.cliEndpoint {
      try self.init(codexModel: fields.decode(String.self, forKey: .model))
      return
    }
    try self.init(
      address: fields.decode(String.self, forKey: .endpoint),
      model: fields.decode(String.self, forKey: .model))
  }
  public init(address: String, model: String) throws {
    guard
      let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
      let host = parts.host, parts.user == nil, parts.password == nil, parts.query == nil,
      parts.fragment == nil,
      parts.scheme == "https"
        || (parts.scheme == "http" && Self.loopbackHosts.contains(host.lowercased())),
      let url = parts.url
    else { throw ServiceError.address }
    subscriptionAccount = nil
    self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !self.model.isEmpty else { throw ServiceError.model }
    endpoint =
      url.lastPathComponent == "completions" ? url : url.appendingPathComponent("chat/completions")
  }
  // Never follow redirects with model credentials or selected document text.
  final class DirectRequest: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse,
      newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
      completionHandler(nil)
    }
  }

  public func stream(
    question: String, quote: String?, previousAnswer: String? = nil, key: String?,
    onText: (String) async throws -> Void
  ) async throws {
    let prepared = try prepare(question: question, quote: quote, previousAnswer: previousAnswer)
    try await stream(prepared: prepared, key: key, onText: onText)
  }

  public func stream(
    prepared: PreparedProviderRequest, key: String?, onText: (String) async throws -> Void
  ) async throws {
    guard prepared.profile == self else { throw ServiceError.preparedProfile }
    try await send(body: prepared.body, key: key, onText: onText)
  }

  /// The receiver must be the profile originally recorded with the body.
  public func stream(frozenBody: Data, key: String?, cliInput: CodexCLI.Input? = nil, onUsage: (RunUsage) throws -> Void = { _ in }, onFinish: (String) throws -> Void = { _ in }, onText: (String) async throws -> Void)
    async throws
  {
    try checkFrozenBody(frozenBody)
    try await send(body: frozenBody, key: key, cliInput: cliInput, onUsage: onUsage, onFinish: onFinish, onText: onText)
  }

  public func stream(
    frozenBody: Data, recordedProfile: ProviderProfile, key: String?, cliInput: CodexCLI.Input? = nil, onUsage: (RunUsage) throws -> Void = { _ in }, onFinish: (String) throws -> Void = { _ in },
    onText: (String) async throws -> Void
  ) async throws {
    guard self == recordedProfile else { throw ServiceError.preparedProfile }
    try await stream(frozenBody: frozenBody, key: key, cliInput: cliInput, onUsage: onUsage, onFinish: onFinish, onText: onText)
  }

  func send(body: Data, key: String?, agent: PupuStream? = nil, configuration: URLSessionConfiguration = .ephemeral, cliInput: CodexCLI.Input? = nil, onUsage: (RunUsage) throws -> Void = { _ in }, onFinish: (String) throws -> Void = { _ in }, onText: (String) async throws -> Void) async throws {
    if isCodexCLI {
      try await CodexCLI.stream(body: body, model: model, input: cliInput, onUsage: onUsage, onFinish: onFinish, onText: onText)
      return
    }
    if subscriptionAccount != nil {
      try await SubscriptionService.shared.send(body: body, profile: self, agent: agent, onUsage: onUsage, onText: onText)
      try onFinish("stop")
      return
    }
    let session = URLSession(
      configuration: configuration, delegate: DirectRequest(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let request = urlRequest(body: body, bearer: key)
    let (bytes, response) = try await session.bytes(for: request)
    defer { bytes.task.cancel() }
    try await withTaskCancellationHandler {
      try await consumeChat(bytes, response: response, agent: agent, onUsage: onUsage, onFinish: onFinish, onText: onText)
    } onCancel: {
      bytes.task.cancel()
    }
  }

  private func consumeChat(_ bytes: URLSession.AsyncBytes, response: URLResponse, agent: PupuStream?,
                           onUsage: (RunUsage) throws -> Void, onFinish: (String) throws -> Void,
                           onText: (String) async throws -> Void) async throws {
    guard let http = response as? HTTPURLResponse else { throw ServiceError.protocolError }
    guard (200..<300).contains(http.statusCode) else {
      if agent != nil, [400, 422, 501].contains(http.statusCode) {
        var detail = Data()
        for try await byte in bytes { detail.append(byte); if detail.count >= 8192 { break } }
        let reason = String(decoding: detail, as: UTF8.self).lowercased()
        if reason.isEmpty || PupuCompatibility.mentionsTools(reason) || http.statusCode == 501 {
          throw PupuCompatibility.unsupported
        }
      }
      throw ServiceError.http(http.statusCode)
    }
    var received = false
    var endReason: String?
    for try await line in bytes.lines {
      try Task.checkCancellation()
      guard line.hasPrefix("data:") else { continue }
      let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
      if payload == "[DONE]" {
        if let endReason, endReason != "stop" && !(endReason == "tool_calls" && agent?.hasCalls == true) { throw ServiceError.truncated }
        guard received || agent?.hasCalls == true else { throw ServiceError.emptyAnswer }
        return
      }
      guard let object = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any]
      else { throw ServiceError.protocolError }
      if let error = object["error"] as? [String: Any] {
        // Only classify known codes. Service messages can contain request material.
        let code = error["code"] as? String ?? error["type"] as? String
        switch code?.lowercased() {
        case "insufficient_balance", "insufficient_quota": throw ServiceError.streamQuota
        case "invalid_api_key", "authentication_error": throw ServiceError.streamAuth
        case "rate_limit_exceeded", "rate_limit_error": throw ServiceError.streamRateLimit
        default:
          if agent != nil, PupuCompatibility.mentionsTools(error["param"] as? String ?? error["message"] as? String ?? "") {
            throw PupuCompatibility.unsupported
          }
          throw ServiceError.streamError
        }
      }
      guard let choices = object["choices"] as? [[String: Any]] else { throw ServiceError.protocolError }
      if let usage = object["usage"] as? [String: Any] { try onUsage(RunUsage(chat: usage)) }
      if let item = choices.first {
        if let delta = item["delta"] as? [String: Any] { try agent?.chatDelta(delta) }
        if let value = (item["delta"] as? [String: Any])?["content"] as? String, !value.isEmpty {
          received = true
          try await onText(value)
        }
        if let reason = item["finish_reason"] as? String { endReason = reason; try onFinish(reason) }
      }
    }
    if received && endReason == "stop" || agent?.hasCalls == true && endReason == "tool_calls" { return }
    throw ServiceError.interrupted
  }
}

public enum Credentials {
  private static func query(_ profile: ProviderProfile) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "LivingAtlas.ModelCredential",
      kSecAttrAccount as String: profile.endpoint.absoluteString,
    ]
  }
  public static func contains(_ profile: ProviderProfile) -> Bool {
    guard profile.usesAPIKey else { return false }
    return SecItemCopyMatching(query(profile) as CFDictionary, nil) == errSecSuccess
  }
  public static func read(_ profile: ProviderProfile) throws -> String? {
    guard profile.usesAPIKey else { return nil }
    var q = query(profile)
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = result as? Data else {
      throw ServiceError.keychain(status)
    }
    return String(decoding: data, as: UTF8.self)
  }
  public static func replace(_ key: String, for profile: ProviderProfile) throws {
    var q = query(profile)
    let value = [kSecValueData as String: Data(key.utf8)]
    var status = SecItemUpdate(q as CFDictionary, value as CFDictionary)
    if status == errSecItemNotFound {
      q.merge(value) { _, new in new }
      q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      status = SecItemAdd(q as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw ServiceError.keychain(status) }
  }
  public static func remove(_ profile: ProviderProfile) throws {
    let status = SecItemDelete(query(profile) as CFDictionary)
    guard status == errSecItemNotFound || status == errSecSuccess else {
      throw ServiceError.keychain(status)
    }
  }
}
