import Foundation
import Security
import Testing

@testable import AtlasCore

@Suite struct SubscriptionTests {
  @Test func freshSignInAndAccountIsolation() throws {
    let redirect = URL(string: "http://127.0.0.1:54321/auth/callback")!
    let pending = try SubscriptionSignIn(
      host: "urn:uuid:" + UUID().uuidString, account: nil, redirect: redirect)
    let other = try SubscriptionSignIn(host: pending.host, account: nil, redirect: redirect)
    #expect(
      pending.state != other.state && pending.nonce != other.nonce
        && pending.verifier != other.verifier)
    let params = URLComponents(
      url: pending.authorizationURL(consent: false), resolvingAgainstBaseURL: false)!.queryItems!
    #expect(params.contains(.init(name: "client_id", value: "dynamic_agent_client")))
    #expect(params.contains(.init(name: "code_challenge_method", value: "S256")))
    func callback(_ state: String, _ client: String) -> URL {
      redirect.appending(queryItems: [
        .init(name: "state", value: state), .init(name: "code", value: "example"),
        .init(name: "client_id", value: client),
      ])
    }
    #expect(try pending.callback(callback(pending.state, "registered")).client == "registered")
    #expect(throws: PlanError.self) { try pending.callback(callback(other.state, "registered")) }
    #expect(throws: PlanError.self) {
      try pending.callback(callback(pending.state, "dynamic_agent_client"))
    }
    let returning = try SubscriptionSignIn(
      host: pending.host,
      account: SubscriptionAccount(id: "registered", subject: "one", email: nil), redirect: redirect
    )
    #expect(throws: PlanError.self) { try returning.callback(callback(returning.state, "other")) }
    #expect(throws: PlanError.self) {
      try returning.callback(
        redirect.appending(queryItems: [
          .init(name: "state", value: returning.state),
          .init(name: "error", value: "access_denied"),
        ]))
    }
  }

  @Test func loopbackAcceptsOnlyCurrentAttempt() async throws {
    let server = try SubscriptionCallback()
    defer { server.stop() }
    let uri = try await server.start()
    #expect(uri.host == "127.0.0.1")
    server.expect("current")
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    func url(_ state: String) -> URL {
      uri.appending(queryItems: [
        .init(name: "state", value: state), .init(name: "code", value: "fixture"),
      ])
    }
    let (_, bad) = try await session.data(from: url("stale"))
    #expect((bad as? HTTPURLResponse)?.statusCode == 400)
    let (_, good) = try await session.data(from: url("current"))
    #expect((good as? HTTPURLResponse)?.statusCode == 200)
    #expect(try await server.callback(expectedState: "current") == url("current"))
  }

  @Test func subscriptionInputAndTerminalEvents() throws {
    let planProfile = try ProviderProfile(subscriptionAccount: "registered", model: "catalog-slug")
    let prepared = try planProfile.prepare(question: "问", quote: "引", previousAnswer: "答")
    let payload = try #require(JSONSerialization.jsonObject(with: prepared.body) as? [String: Any])
    #expect(payload["store"] as? Bool == false && payload["stream"] as? Bool == true)
    #expect(payload["previous_response_id"] == nil && payload["model"] as? String == "catalog-slug")
    #expect(
      (payload["input"] as? [[String: String]])?.map { $0["content"] } == ["答", "所选材料：\n引", "问"])
    func event(_ content: String) throws -> SubscriptionService.StreamEvent {
      try SubscriptionService.event(Data(content.utf8), requestID: "req-1")
    }
    #expect(try event(#"{"type":"response.output_text.delta","delta":"片段"}"#) == .text("片段"))
    #expect(try event(#"{"type":"response.output_text.done"}"#) == .ignore)
    #expect(try event(#"{"type":"response.completed"}"#) == .complete)
    #expect(throws: ServiceError.self) { try event(#"{"type":"response.incomplete"}"#) }
    do {
      _ = try event(
        #"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#
      )
      Issue.record("usage failure must not complete")
    } catch let error as PlanError {
      #expect(error.code == "subscription_sharing_usage_limit_exceeded")
      #expect(error.localizedDescription.contains("req-1"))
    }
    let old = try JSONDecoder().decode(
      ProviderProfile.self,
      from: Data(#"{"endpoint":"https://api.deepseek.com","model":"test"}"#.utf8))
    #expect(old.subscriptionAccount == nil)
    let plan = try ProviderProfile(subscriptionAccount: "registered", model: "catalog-slug")
    let encoded = try JSONEncoder().encode(plan)
    #expect(try JSONDecoder().decode(ProviderProfile.self, from: encoded) == plan)
    #expect(plan.endpoint.absoluteString == "https://api.openai.com/v1/responses")
    #expect(try Credentials.read(plan) == nil)
  }

  @Test func identityRequiresIssuerSignatureAudienceNonceAndAccount() throws {
    let privateKey = try #require(
      SecKeyCreateRandomKey(
        [
          kSecAttrKeyType: kSecAttrKeyTypeRSA,
          kSecAttrKeySizeInBits: 2048,
        ] as CFDictionary, nil))
    let publicKey = try #require(SecKeyCopyPublicKey(privateKey))
    let encoded = try #require(SecKeyCopyExternalRepresentation(publicKey, nil) as Data?)
    // Security emits PKCS#1 for a 2048-bit RSA key (256-byte unsigned modulus and exponent 65537).
    let jwk = [
      [
        "kty": "RSA", "kid": "fixture", "n": Data(encoded.dropFirst(9).prefix(256)).base64url,
        "e": "AQAB",
      ]
    ]
    let head = Data(#"{"alg":"RS256","kid":"fixture"}"#.utf8).base64url
    let claims: [String: Any] = [
      "iss": "https://auth.openai.com", "aud": "registered", "nonce": "fresh", "sub": "account",
      "exp": 1000,
    ]
    let body = try JSONSerialization.data(withJSONObject: claims).base64url
    let signed = Data((head + "." + body).utf8)
    let signature = try #require(
      SecKeyCreateSignature(privateKey, .rsaSignatureMessagePKCS1v15SHA256, signed as CFData, nil)
        as Data?)
    let token = head + "." + body + "." + signature.base64url
    func validate(
      _ token: String, client: String = "registered", nonce: String = "fresh", at: Double = 999,
      account: SubscriptionAccount? = nil
    ) throws -> SubscriptionAccount {
      try PlanIdentity.validate(
        token, keys: jwk, client: client, nonce: nonce, returning: account,
        now: Date(timeIntervalSince1970: at))
    }
    #expect(try validate(token).subject == "account")
    #expect(throws: PlanError.self) { try validate(token, client: "other") }
    #expect(throws: PlanError.self) { try validate(token, nonce: "stale") }
    #expect(throws: PlanError.self) { try validate(token, at: 1001) }
    #expect(throws: PlanError.self) {
      try validate(
        token, account: SubscriptionAccount(id: "registered", subject: "other", email: nil))
    }
    #expect(throws: PlanError.self) { try validate(head + "." + body + ".ZmFrZQ") }
  }
}

private final class PlanFixtureProtocol: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool {
    request.url?.host == "api.openai.com"
  }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    guard let url = request.url else { return }
    var status = 200
    let body: String
    switch (url.path, request.value(forHTTPHeaderField: "Authorization")) {
    case ("/v1/models", "Bearer fixture"):
      body =
        #"{"models":[{"slug":"listed","display_name":"Test Model","visibility":"list"},{"visibility":"hide"}]}"#
    case ("/v1/responses", "Bearer fixture"):
      body = """
        data: {"type":"response.created"}

        data: {"type":"response.output_text.delta","delta":"原句"}

        data: {"type":"response.completed"}

        data: {"type":"response.output_text.delta","delta":"迟到"}

        """
    case ("/v1/responses", "Bearer limited"):
      body = """
        data: {"type":"response.output_text.delta","delta":"已有回答"}

        data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}

        """
    case ("/v1/responses", "Bearer truncated"):
      body = """
        data: {"type":"response.output_text.delta","delta":"已收到"}

        """
    default:
      status = 403
      body = #"{"detail":"restricted"}"#
    }
    let response = HTTPURLResponse(
      url: url, statusCode: status, httpVersion: "HTTP/1.1",
      headerFields: ["x-request-id": "fixture-1"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

extension SubscriptionTests {
  @Test func selectedAccountCatalogAndProviderStreams() async throws {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.protocolClasses = [PlanFixtureProtocol.self]
    let session = URLSession(configuration: cfg)
    defer { session.invalidateAndCancel() }
    let locks = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: locks) }
    let service = SubscriptionService(
      session: session, locks: locks,
      readTokens: { account in
        PlanTokens(
          access: account, refresh: "mock", idToken: "mock",
          expires: Date().addingTimeInterval(3600),
          scopes: account == "no-scope" ? [] : ["chatgpt.tokens.use.direct"])
      }, writeTokens: { _, _ in Issue.record("fixture token must not rotate") })
    #expect(try await service.models(account: "fixture").map(\.slug) == ["listed"])
    await #expect(throws: PlanError.self) { try await service.models(account: "no-scope") }
    var output = ""
    try await service.stream(
      account: "fixture", model: "listed", question: "问", quote: "选句", previous: nil
    ) { output += $0 }
    #expect(output == "原句")
    output = ""
    await #expect(throws: PlanError.self) {
      try await service.stream(
        account: "limited", model: "listed", question: "问", quote: nil, previous: nil
      ) { output += $0 }
    }
    #expect(output == "已有回答")
    output = ""
    await #expect(throws: ServiceError.self) {
      try await service.stream(
        account: "truncated", model: "listed", question: "问", quote: nil, previous: nil
      ) { output += $0 }
    }
    #expect(output == "已收到")
  }
}

extension SubscriptionTests {
  @Test func loopbackRegistrationRefreshAndSignOut() async throws {
    let id = UUID().uuidString
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(id)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let server = Process()
    let portPipe = Pipe()
    server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    server.arguments = [try #require(Bundle.module.url(forResource: "oauth_server", withExtension: "py")).path,
                        directory.appendingPathComponent("mock-key").path, id]
    server.standardOutput = portPipe
    try server.run()
    defer { server.terminate(); server.waitUntilExit() }
    let port = try #require(Int(String(decoding: portPipe.fileHandleForReading.availableData, as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)))
    let base = URL(string: "http://127.0.0.1:\(port)")!
    let defaults = try #require(UserDefaults(suiteName: id))
    defer { defaults.removePersistentDomain(forName: id); try? SubscriptionVault.write(nil, id: id) }
    let service = SubscriptionService(endpoints: .init(authorize: base.appendingPathComponent("authorize"),
      token: base.appendingPathComponent("token"), revoke: base.appendingPathComponent("revoke"),
      jwks: base.appendingPathComponent("jwks"), responses: base.appendingPathComponent("responses")),
      defaults: defaults, locks: directory)
    let account = try await service.signIn(account: nil, requestConsent: false) { url in
      let query = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
      #expect(query["client_id"] == "dynamic_agent_client" && query["response_type"] == "code")
      #expect(query["code_challenge_method"] == "S256" && query["code_challenge"]?.count == 43)
      #expect(query["agent_name_hint"] == "Living Atlas" && query["resource"] == SubscriptionService.resource)
      #expect(query["ext_agent_host_id"] == defaults.string(forKey: "ChatGPT.host"))
      #expect(query["scope"] == "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct")
      #expect(query["redirect_uri"]?.hasSuffix("/callback") == true)
      URLSession.shared.dataTask(with: url) { _, _, _ in }.resume()
      return true
    }
    #expect(account.id == id && account.email == "mock@example.invalid")
    #expect(try SubscriptionVault.read(id)?.access == "expiring")
    var answer = ""
    try await service.stream(account: id, model: "mock", question: "ping", quote: nil, previous: nil) { answer += $0 }
    #expect(answer == "OK")
    #expect(try SubscriptionVault.read(id)?.refresh == "rotated")
    #expect(try await service.signOut(account: id))
    #expect(try SubscriptionVault.read(id) == nil)
    #expect(await service.accounts().isEmpty)
    #expect(defaults.string(forKey: "ChatGPT.host") != nil)
    let invalid = PlanTokens(access: "expired", refresh: "revoked", idToken: "fixture", expires: .distantPast,
                             scopes: ["chatgpt.tokens.use.direct"])
    try SubscriptionVault.write(invalid, id: id)
    do {
      try await service.stream(account: id, model: "mock", question: "ping", quote: nil, previous: nil) { _ in }
      Issue.record("A rejected refresh must stop inference")
    } catch let error as PlanError {
      #expect(error.localizedDescription == CoreL10n.OAuth.expired)
    }
    #expect(try SubscriptionVault.read(id) == nil)

  }
}
