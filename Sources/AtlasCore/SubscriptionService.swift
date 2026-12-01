import CryptoKit
import Darwin
import Foundation

struct PlanError: LocalizedError {
  let message: String
  let code: String?
  let status: Int?
  let rejectsTools: Bool
  init(_ message: String, code: String? = nil, status: Int? = nil, rejectsTools: Bool = false) {
    self.rejectsTools = rejectsTools
    self.status = status
    self.message = message
    self.code = code
  }
  var errorDescription: String? { message }
}

public struct PlanModel: Identifiable, Hashable, Sendable {
  public let slug: String
  public let display_name: String
  public var id: String { slug }
}

public actor SubscriptionService {
  public static let shared = SubscriptionService()
  static let resource = "https://api.openai.com/v1"
  static let responses = URL(string: resource + "/responses")!
  struct Endpoints {
    var authorize = URL(string: "https://auth.openai.com/api/accounts/authorize")!
    var token = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!
    var revoke = URL(string: "https://auth.openai.com/api/accounts/oauth/revoke")!
    var jwks = URL(string: "https://auth.openai.com/.well-known/jwks.json")!
    var responses = SubscriptionService.responses
    var models = URL(string: SubscriptionService.resource + "/models")!
  }
  private let endpoints: Endpoints
  private let session: URLSession
  private let defaults: UserDefaults
  private let locks: URL?
  private let readTokens: (String) throws -> PlanTokens?
  private let writeTokens: (PlanTokens?, String) throws -> Void

  init(
    endpoints: Endpoints = .init(), defaults: UserDefaults = .standard, session: URLSession? = nil, locks: URL? = nil,
    readTokens: @escaping (String) throws -> PlanTokens? = SubscriptionVault.read,
    writeTokens: @escaping (PlanTokens?, String) throws -> Void = SubscriptionVault.write
  ) {
    self.endpoints = endpoints
    self.locks = locks
    self.readTokens = readTokens
    self.writeTokens = writeTokens
    self.defaults = defaults
    self.session =
      session
      ?? URLSession(
        configuration: .ephemeral,
        delegate: ProviderProfile.DirectRequest(), delegateQueue: nil)
  }

  public func accounts() -> [SubscriptionAccount] {
    guard let data = defaults.data(forKey: "ChatGPT.registrations"),
      let saved = try? JSONDecoder().decode([SubscriptionAccount].self, from: data)
    else { return [] }
    return saved
  }
  public func permitsInference(account: String) throws -> Bool {
    try readTokens(account)?.permitsInference == true
  }
  private func hostID() -> String {
    if let host = defaults.string(forKey: "ChatGPT.host") { return host }
    let host = "urn:uuid:" + UUID().uuidString.lowercased()
    defaults.set(host, forKey: "ChatGPT.host")
    return host
  }

  public func signIn(
    account: SubscriptionAccount?, requestConsent: Bool,
    open: @escaping @MainActor (URL) -> Bool
  ) async throws -> SubscriptionAccount {
    let listener = try SubscriptionCallback()
    defer { listener.stop() }
    let redirect = try await listener.start()
    try Task.checkCancellation()
    let attempt = try SubscriptionSignIn(host: hostID(), account: account, redirect: redirect)
    listener.expect(attempt.state)
    guard await open(attempt.authorizationURL(consent: requestConsent, endpoint: endpoints.authorize)) else {
      throw PlanError(CoreL10n.OAuth.browser)
    }
    let callback = try attempt.callback(try await listener.callback(expectedState: attempt.state))
    let body = try await form(
      endpoints.token,
      [
        "grant_type": "authorization_code", "client_id": callback.client, "code": callback.code,
        "code_verifier": attempt.verifier, "redirect_uri": redirect.absoluteString,
        "resource": Self.resource,
      ])
    let tokens = try parseTokens(body, previous: nil)
    let data = try await fetch(
      URLRequest(url: endpoints.jwks),
      retryOnce: true)
    guard let jwks = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let keys = jwks["keys"] as? [[String: Any]]
    else { throw PlanError(CoreL10n.OAuth.jwks) }
    let identity = try PlanIdentity.validate(
      tokens.idToken, keys: keys, client: callback.client,
      nonce: attempt.nonce,
      returning: account ?? accounts().first(where: { $0.id == callback.client }))
    let lock = try await sessionLock(id: identity.id)
    defer { Darwin.close(lock) }
    try Task.checkCancellation()
    try writeTokens(tokens, identity.id)
    var saved = accounts().filter { $0.id != identity.id }
    saved.append(identity)
    defaults.set(try JSONEncoder().encode(saved), forKey: "ChatGPT.registrations")
    return identity
  }

  private func parseTokens(_ data: Data, previous: PlanTokens?) throws -> PlanTokens {
    let error = PlanError(CoreL10n.OAuth.credentials)
    guard let body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let access = body["access_token"] as? String, !access.isEmpty,
      let id = (body["id_token"] as? String) ?? previous?.idToken, !id.isEmpty,
      (body["token_type"] as? String)?.lowercased() == "bearer",
      let duration = body["expires_in"] as? Double, duration > 0
    else { throw error }
    let scopes =
      (body["scope"] as? String).map { Set($0.split(separator: " ").map(String.init)) } ?? previous?
      .scopes ?? []
    let refresh = body["refresh_token"] as? String ?? previous?.refresh ?? ""
    // An identity-only consent may omit offline_access. Keep the verified account and offer reauthorization.
    guard !scopes.contains("chatgpt.tokens.use.direct") || !refresh.isEmpty else { throw error }
    return PlanTokens(
      access: access, refresh: refresh, idToken: id, expires: Date().addingTimeInterval(duration),
      scopes: scopes)
  }

  private func form(_ url: URL, _ params: [String: String]) async throws -> Data {
    // Use the unreserved set for form encoding so literal '+' and '&' survive the exchange.
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
    var request = URLRequest(url: url)
    request.timeoutInterval = url == endpoints.revoke ? 6 : 30
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(
      params.map { key, value in
        key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
      }.joined(separator: "&").utf8)
    // Token exchange/rotation is single-use. Only a revocation can safely be repeated.
    return try await fetch(request, retryOnce: request.url?.lastPathComponent == "revoke")
  }

  private func fetch(_ request: URLRequest, retryOnce: Bool) async throws -> Data {
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch let error as URLError
      where retryOnce && [.timedOut, .networkConnectionLost].contains(error.code)
    {
      try await Task.sleep(nanoseconds: 500_000_000)
      return try await fetch(request, retryOnce: false)
    }
    if retryOnce, let http = response as? HTTPURLResponse, (500...599).contains(http.statusCode) {
      try await Task.sleep(nanoseconds: 500_000_000)
      return try await fetch(request, retryOnce: false)
    }
    try Self.check(response, data: data)
    return data
  }

  /// Refresh tokens rotate. Serialize read → renew → write across app windows and processes.
  private func sessionLock(id: String) async throws -> Int32 {
    let dir =
      try locks
      ?? FileManager.default.url(
        for: .applicationSupportDirectory, in: .userDomainMask,
        appropriateFor: nil, create: true
      )
      .appendingPathComponent("Living Atlas/Session Locks", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let name = Data(SHA256.hash(data: Data(id.utf8))).base64url
    let fd = Darwin.open(
      dir.appendingPathComponent(name).path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw PlanError(CoreL10n.OAuth.session) }
    do {
      while flock(fd, LOCK_EX | LOCK_NB) != 0 {
        guard errno == EWOULDBLOCK || errno == EINTR else { throw PlanError(CoreL10n.OAuth.lock) }
        try await Task.sleep(nanoseconds: 80_000_000)
      }
      try Task.checkCancellation()
      return fd
    } catch {
      Darwin.close(fd)
      throw error
    }
  }

  private func credential(_ id: String) async throws -> String {
    let lock = try await sessionLock(id: id)
    defer { Darwin.close(lock) }
    guard let old = try readTokens(id) else { throw PlanError(CoreL10n.OAuth.signIn) }
    guard old.permitsInference else { throw PlanError(CoreL10n.OAuth.permission) }
    if old.expires.timeIntervalSinceNow > 90 { return old.access }
    let data: Data
    do {
      data = try await form(
        endpoints.token,
        [
          "grant_type": "refresh_token", "refresh_token": old.refresh, "client_id": id,
          "resource": Self.resource,
        ])
    } catch let error as PlanError {
      if error.status == 401 || [
          "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
          "refresh_token_invalidated", "refresh_token_reused",
        ].contains(error.code ?? "")
      {
        try writeTokens(nil, id)
        throw PlanError(CoreL10n.OAuth.expired)
      }
      throw error
    }
    let updated = try parseTokens(data, previous: old)
    try writeTokens(updated, id)
    guard updated.permitsInference else { throw PlanError(CoreL10n.OAuth.disabled) }
    return updated.access
  }

  public func signOut(account id: String) async throws -> Bool {
    let lock = try await sessionLock(id: id)
    defer { Darwin.close(lock) }
    func forget() throws {
      try writeTokens(nil, id)
      defaults.set(try JSONEncoder().encode(accounts().filter { $0.id != id }), forKey: "ChatGPT.registrations")
    }
    guard let tokens = try readTokens(id) else { try forget(); return true }
    try forget()
    if tokens.refresh.isEmpty { return true }
    var remote = false
    do {
      _ = try await form(
        endpoints.revoke,
        [
          "token": tokens.refresh, "token_type_hint": "refresh_token", "client_id": id,
        ])
      remote = true
    } catch { /* Local sign-out still removes all tokens. Report remote status to the user. */  }
    return remote
  }

  public func models(account: String) async throws -> [PlanModel] {
    var request = URLRequest(url: endpoints.models)
    request.setValue(
      "Bearer " + (try await credential(account)), forHTTPHeaderField: "Authorization")
    let data = try await fetch(request, retryOnce: true)
    struct Catalog: Decodable {
      struct Entry: Decodable {
        let slug: String?
        let display_name: String?
        let visibility: String?
      }
      let models: [Entry]
    }
    let available = try JSONDecoder().decode(Catalog.self, from: data).models.compactMap {
      entry -> PlanModel? in
      guard entry.visibility == "list", let slug = entry.slug, !slug.isEmpty else { return nil }
      return PlanModel(slug: slug, display_name: entry.display_name ?? slug)
    }
    guard !available.isEmpty else { throw PlanError(CoreL10n.OAuth.noModels) }
    return available
  }

  static func check(_ response: URLResponse, data: Data) throws {
    guard let http = response as? HTTPURLResponse else { throw PlanError(CoreL10n.OAuth.response) }
    guard (200..<300).contains(http.statusCode) else {
      let info = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
      let details = info?["error"] as? [String: Any]
      throw failure(
        status: http.statusCode, code: details?["code"] as? String ?? info?["error"] as? String,
        param: details?["param"] as? String,
        request: http.value(forHTTPHeaderField: "x-request-id"),
        shape: details != nil ? "error" : (info?["detail"] != nil ? "detail" : nil))
    }
  }

  static func failure(
    status: Int?, code: String?, param: String?, request: String?, shape: String? = nil
  ) -> PlanError {
    let message: String
    switch code {
    case "subscription_sharing_usage_limit_exceeded":
      message = CoreL10n.OAuth.limit
    case "subscription_sharing_user_not_eligible":
      message = CoreL10n.OAuth.eligibility
    case "subscription_sharing_unsupported_capability", "subscription_sharing_route_not_supported":
      message = CoreL10n.OAuth.unsupported
    case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable":
      message = CoreL10n.OAuth.unavailable
    default:
      switch status {
      case 401: message = CoreL10n.OAuth.unauthorized
      case 403: message = CoreL10n.OAuth.forbidden
      case 429: message = CoreL10n.OAuth.limited
      case 503: message = CoreL10n.OAuth.offline
      default: message = CoreL10n.OAuth.failed
      }
    }
    // Keep identifiers for diagnostics, never persist response bodies that can contain user content or tokens.
    let allowed = CharacterSet(
      charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-[]")
    let safe = [code, param, request, shape].compactMap { $0 }.filter {
      !$0.isEmpty && $0.count <= 96 && $0.unicodeScalars.allSatisfy(allowed.contains)
    }
    let fields = (status.map { ["HTTP \($0)"] } ?? []) + safe
    return PlanError(
      message + (fields.isEmpty ? "" : "（" + fields.joined(separator: " · ") + "）"), code: code, status: status,
      rejectsTools: code == "subscription_sharing_unsupported_capability" ||
        (["unsupported_parameter", "unsupported_value", "unknown_parameter"].contains(code ?? "") &&
          ["tools", "tool_choice", "include"].contains(param ?? "")))
  }

  enum StreamEvent: Equatable {
    case ignore
    case text(String)
    case complete
  }
  static func event(_ data: Data, requestID: String?) throws -> StreamEvent {
    guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let type = obj["type"] as? String
    else { throw PlanError(CoreL10n.OAuth.event) }
    switch type {
    case "response.output_text.delta", "response.refusal.delta":
      guard let delta = obj["delta"] as? String else { throw PlanError(CoreL10n.OAuth.delta) }
      return .text(delta)
    case "response.completed": return .complete
    case "response.incomplete": throw ServiceError.truncated
    case "response.failed", "error":
      let response = obj["response"] as? [String: Any]
      let detail = response?["error"] as? [String: Any] ?? obj["error"] as? [String: Any] ?? obj
      throw failure(
        status: nil, code: detail["code"] as? String, param: detail["param"] as? String,
        request: requestID)
    default: return .ignore
    }
  }

  public func stream(
    account: String, model: String, question: String, quote: String?, previous: String?,
    onText: (String) async throws -> Void
  ) async throws {
    let profile = try ProviderProfile(subscriptionAccount: account, model: model)
    let prepared = try profile.prepare(question: question, quote: quote, previousAnswer: previous)
    try await send(body: prepared.body, profile: profile, onText: onText)
  }

  func send(body: Data, profile: ProviderProfile, agent: PupuStream? = nil, onUsage: (RunUsage) throws -> Void = { _ in }, onText: (String) async throws -> Void)
    async throws
  {
    guard let account = profile.subscriptionAccount, profile.endpoint == Self.responses
    else { throw ServiceError.preparedProfile }
    var request = profile.urlRequest(body: body, bearer: try await credential(account))
    request.url = endpoints.responses
    let (bytes, response) = try await session.bytes(for: request)
    defer { bytes.task.cancel() }
    try await withTaskCancellationHandler {
      try await Self.consume(bytes, response: response, agent: agent, onUsage: onUsage, onText: onText)
    } onCancel: {
      bytes.task.cancel()
    }
  }

  static func consume(
    _ bytes: URLSession.AsyncBytes, response: URLResponse, agent: PupuStream? = nil, onUsage: (RunUsage) throws -> Void,
    onText: (String) async throws -> Void
  ) async throws {
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      var body = Data()
      for try await byte in bytes {
        body.append(byte)
        if body.count >= 32768 { break }
      }
      try Self.check(response, data: body)
      throw ServiceError.protocolError
    }
    var received = false
    for try await line in bytes.lines {
      try Task.checkCancellation()
      guard line.hasPrefix("data:") else { continue }
      let data = Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8)
      switch try Self.event(data, requestID: http.value(forHTTPHeaderField: "x-request-id")) {
      case .ignore: continue
      case .text(let value):
        if !value.isEmpty { received = true; try await onText(value) }
      case .complete:
        if let event = try JSONSerialization.jsonObject(with: data) as? [String: Any],
           let response = event["response"] as? [String: Any] {
          try agent?.completedResponse(response)
          if let usage = response["usage"] as? [String: Any] { try onUsage(RunUsage(responses: usage)) }
        }
        guard received || agent?.hasCalls == true else { throw ServiceError.emptyAnswer }
        return
      }
    }
    throw ServiceError.interrupted
  }
}
