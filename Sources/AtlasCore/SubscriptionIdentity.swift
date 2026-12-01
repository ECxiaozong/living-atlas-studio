import CryptoKit
import Foundation
import Security

public struct SubscriptionAccount: Codable, Identifiable, Hashable, Sendable {
  public let id: String
  let subject: String
  let email: String?
  public var label: String { "\(email ?? "ChatGPT") · \(id.suffix(7))" }
}

struct PlanTokens: Codable {
  var access: String
  var refresh: String
  var idToken: String
  var expires: Date
  var scopes: Set<String>
  var permitsInference: Bool { scopes.contains("chatgpt.tokens.use.direct") }
}

enum SubscriptionVault {
  static func account(_ id: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "LivingAtlas.ChatGPT.Session", kSecAttrAccount as String: id,
    ]
  }
  static func read(_ id: String) throws -> PlanTokens? {
    var query = account(id)
    query[kSecReturnData as String] = true
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data else {
      throw ServiceError.keychain(status)
    }
    return try JSONDecoder().decode(PlanTokens.self, from: data)
  }
  static func write(_ tokens: PlanTokens?, id: String) throws {
    let query = account(id)
    guard let tokens else {
      let status = SecItemDelete(query as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else {
        throw ServiceError.keychain(status)
      }
      return
    }
    let data = try JSONEncoder().encode(tokens)
    let value = [kSecValueData as String: data]
    var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
    if status == errSecItemNotFound {
      var item = query.merging(value) { _, new in new }
      item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      status = SecItemAdd(item as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw ServiceError.keychain(status) }
  }
}

struct SubscriptionSignIn {
  let state: String
  let nonce: String
  let verifier: String
  let host: String
  let account: SubscriptionAccount?
  let redirect: URL

  init(host: String, account: SubscriptionAccount?, redirect: URL) throws {
    self.host = host
    self.account = account
    self.redirect = redirect
    func random() throws -> String {
      var bytes = [UInt8](repeating: 0, count: 32)
      guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
        throw PlanError(CoreL10n.OAuth.random)
      }
      return Data(bytes).base64url
    }
    state = try random()
    nonce = try random()
    verifier = try random()
  }

  func authorizationURL(consent: Bool, endpoint: URL = SubscriptionService.Endpoints().authorize) -> URL {
    var params = [
      "client_id": account?.id ?? "dynamic_agent_client", "ext_agent_host_id": host,
      "response_type": "code", "redirect_uri": redirect.absoluteString,
      "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
      "resource": SubscriptionService.resource, "state": state, "nonce": nonce,
      "code_challenge_method": "S256",
      "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).base64url,
    ]
    if account == nil { params["agent_name_hint"] = "Living Atlas" }
    if let email = account?.email { params["login_hint"] = email }
    if consent { params["prompt"] = "consent" }
    var url = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
    url.queryItems = params.map(URLQueryItem.init)
    return url.url!
  }

  func callback(_ url: URL) throws -> (code: String, client: String) {
    guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
      parts.scheme == redirect.scheme, parts.host == redirect.host, parts.port == redirect.port,
      parts.path == redirect.path, parts.fragment == nil
    else { throw PlanError(CoreL10n.OAuth.redirect) }
    var values = [String: String]()
    for item in parts.queryItems ?? [] {
      guard values[item.name] == nil, let value = item.value else { throw PlanError(CoreL10n.OAuth.parameters) }
      values[item.name] = value
    }
    guard values["state"] == state else { throw PlanError(CoreL10n.OAuth.state) }
    if let error = values["error"] {
      if error == "access_denied" { throw PlanError(CoreL10n.OAuth.denied, code: error) }
      throw SubscriptionService.failure(status: nil, code: error, param: nil, request: nil)
    }
    guard let code = values["code"], !code.isEmpty,
      let client = values["client_id"] ?? account?.id, !client.isEmpty,
      client != "dynamic_agent_client",
      account == nil || account?.id == client
    else { throw PlanError(CoreL10n.OAuth.registration) }
    return (code, client)
  }
}

extension Data {
  var base64url: String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
  init?(urlEncoded text: String) {
    let raw = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    self.init(base64Encoded: raw + String(repeating: "=", count: (4 - raw.count % 4) % 4))
  }
}

enum PlanIdentity {
  // Construct a PKCS#1 RSA public key from the modulus and exponent in OpenAI's JWKS.
  static func rsaKey(modulus: Data, exponent: Data) -> SecKey? {
    func der(_ tag: UInt8, _ content: Data) -> Data {
      let n = content.count
      var size = [UInt8]()
      var length = n
      while length > 0 {
        size.insert(UInt8(length & 255), at: 0)
        length >>= 8
      }
      let prefix = n < 128 ? [UInt8(n)] : [UInt8(128 + size.count)] + size
      return Data([tag] + prefix) + content
    }
    func integer(_ raw: Data) -> Data {
      let positive = raw.first.map { $0 >= 128 } == true ? Data([0]) + raw : raw
      return der(0x02, positive)
    }
    return SecKeyCreateWithData(
      der(0x30, integer(modulus) + integer(exponent)) as CFData,
      [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        as CFDictionary, nil)
  }

  static func validate(
    _ token: String, keys: [[String: Any]], client: String, nonce: String,
    returning: SubscriptionAccount?, now: Date = Date()
  ) throws -> SubscriptionAccount {
    let invalid = PlanError(CoreL10n.OAuth.identity)
    let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 3, let header = Data(urlEncoded: parts[0]),
      let payload = Data(urlEncoded: parts[1]),
      let signature = Data(urlEncoded: parts[2]),
      let h = try JSONSerialization.jsonObject(with: header) as? [String: Any],
      h["alg"] as? String == "RS256",
      let kid = h["kid"] as? String,
      let jwk = keys.first(where: {
        $0["kid"] as? String == kid && $0["kty"] as? String == "RSA"
          && ($0["use"] == nil || $0["use"] as? String == "sig")
          && ($0["alg"] == nil || $0["alg"] as? String == "RS256")
      }),
      let n = (jwk["n"] as? String).flatMap(Data.init(urlEncoded:)),
      let e = (jwk["e"] as? String).flatMap(Data.init(urlEncoded:)),
      let key = rsaKey(modulus: n, exponent: e),
      SecKeyVerifySignature(
        key, .rsaSignatureMessagePKCS1v15SHA256,
        Data(parts[0...1].joined(separator: ".").utf8) as CFData,
        signature as CFData, nil),
      let claims = try JSONSerialization.jsonObject(with: payload) as? [String: Any],
      claims["iss"] as? String == "https://auth.openai.com", claims["nonce"] as? String == nonce,
      let expiry = claims["exp"] as? Double, expiry > now.timeIntervalSince1970,
      let sub = claims["sub"] as? String, !sub.isEmpty,
      returning == nil || (returning?.id == client && returning?.subject == sub)
    else { throw invalid }
    let aud = claims["aud"] as? [String] ?? (claims["aud"] as? String).map { [$0] } ?? []
    guard aud.contains(client), aud.count == 1 || claims["azp"] as? String == client,
      claims["azp"] == nil || claims["azp"] as? String == client
    else { throw invalid }
    return SubscriptionAccount(id: client, subject: sub, email: claims["email"] as? String ?? claims["name"] as? String)
  }
}
