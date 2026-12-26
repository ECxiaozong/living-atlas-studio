import AtlasCore
import SwiftUI

enum APIProviderPreset: CaseIterable {
  case deepSeek, openAI, gemini, ollama, custom

  var title: String {
    switch self {
    case .deepSeek: "DeepSeek"
    case .openAI: "OpenAI"
    case .gemini: "Gemini"
    case .ollama: AtlasL10n.Settings.ollamaLocal
    case .custom: AtlasL10n.Settings.customProvider
    }
  }

  var values: (address: String, model: String)? {
    switch self {
    case .deepSeek: ("https://api.deepseek.com/v1", "deepseek-chat")
    case .openAI: ("https://api.openai.com/v1", "gpt-4o-mini")
    case .gemini: ("https://generativelanguage.googleapis.com/v1beta/openai", "gemini-2.5-flash")
    case .ollama: ("http://127.0.0.1:11434/v1", "qwen2.5:7b")
    case .custom: nil
    }
  }
}

struct APIModelDraft: Equatable {
  var address = ""
  var model = ""
  var secret = "" {
    didSet { if oldValue.isEmpty || secret.isEmpty { keyAddress = address } }
  }
  private var keyAddress = ""
  var needsKeyConfirmation: Bool {
    guard !secret.isEmpty, let profile = try? parsed() else { return false }
    return (try? ProviderProfile(address: keyAddress, model: model))?.endpoint != profile.endpoint
  }
  var custom = false
  private var originalAddress = ""
  private var originalModel = ""

  init(profile: ProviderProfile? = nil) {
    if let profile {
      address = profile.endpoint.absoluteString
      model = profile.model
      if let match = preset.values { address = match.address }
    } else { select(.deepSeek) }
    originalAddress = address
    originalModel = model
  }

  var preset: APIProviderPreset {
    guard !custom else { return .custom }
    return APIProviderPreset.allCases.first {
      guard let values = $0.values else { return false }
      return model == values.model && (address == values.address || address == values.address + "/chat/completions")
    } ?? .custom
  }

  mutating func select(_ preset: APIProviderPreset) {
    custom = preset == .custom
    guard let values = preset.values else { return }
    address = values.address
    model = values.model
  }

  var keyOptional: Bool { (try? ProviderProfile(address: address, model: "_"))?.isLocalLoopback == true }
  func missingKey(hasKey: Bool) -> Bool {
    !hasKey && !keyOptional && secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var dirty: Bool { !secret.isEmpty || address != originalAddress || model != originalModel }
  func parsed() throws -> ProviderProfile { try ProviderProfile(address: address, model: model) }

  @MainActor func testAndSave(in session: Session, probe: (ProviderProfile) async throws -> Void) async throws -> Self {
    try await probe(parsed())
    try Task.checkCancellation()
    var saved = self
    try saved.save(in: session)
    return saved
  }

  @MainActor mutating func save(in session: Session) throws {
    let profile = try parsed()
    if !secret.isEmpty { try Credentials.replace(secret, for: profile) }
    try session.saveProfile(profile)
    session.defaults.set(try JSONEncoder().encode(profile), forKey: "lastAPIProfile")
    self = APIModelDraft(profile: profile)
  }
}

struct ModelSettings: View {
  @EnvironmentObject var s: Session
  enum Tab { case account, api, codex }
  @ViewState private var tab: Tab = .account
  @Binding var draft: APIModelDraft
  @Binding var testing: Bool
  @ViewState private var message = ""
  @ViewState private var confirmKey = false
  @ViewState private var pendingTest = false
  @ViewState private var messageIsError = false
  @ViewState private var hasKey = false
  @ViewState private var testTask: Task<Void, Never>?
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(AtlasL10n.Center.connectMode).font(AtlasTypeface.reading.font(16))
        Spacer()
        if let profile = s.profile {
          Text(AtlasL10n.Settings.当前服务(profile.serviceLabel, profile.model)).font(.caption)
            .foregroundStyle(AtlasPalette.umber)
        }
      }
      HStack(spacing: 7) {
        AtlasPillOption(title: AtlasL10n.Center.account, selected: tab == .account) { tab = .account }
        AtlasPillOption(title: AtlasL10n.Settings.API密钥, selected: tab == .api) { tab = .api }
        AtlasPillOption(title: AtlasL10n.Settings.本机CodexCLI, selected: tab == .codex) { tab = .codex }
      }
      .disabled(testing)
      if tab == .account {
        SubscriptionSettings(onSave: saveConnection)
      } else if tab == .codex {
        CodexCLISettings(onSave: saveConnection)
      } else {
        Group {
          HStack(spacing: 5) {
            ForEach(APIProviderPreset.allCases, id: \.self) { preset in
              AtlasPillOption(title: preset.title, selected: draft.preset == preset) { draft.select(preset) }
            }
          }
          VStack(alignment: .leading, spacing: 5) {
            Text(AtlasL10n.Settings.服务地址).font(.system(size: 11.5, weight: .medium)).foregroundStyle(AtlasPalette.umber)
            TextField(AtlasL10n.Center.apiAddress, text: $draft.address)
              .textFieldStyle(.plain)
              .font(AtlasTypeface.code.font(13))
              .padding(.horizontal, 10).padding(.vertical, 7)
              .background(AtlasPalette.paperInset.opacity(0.82), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
              .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
          }
          VStack(alignment: .leading, spacing: 5) {
            Text(AtlasL10n.Settings.模型).font(.system(size: 11.5, weight: .medium)).foregroundStyle(AtlasPalette.umber)
            TextField(AtlasL10n.Settings.模型标识, text: $draft.model)
              .textFieldStyle(.plain)
              .font(AtlasTypeface.code.font(13))
              .padding(.horizontal, 10).padding(.vertical, 7)
              .background(AtlasPalette.paperInset.opacity(0.82), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
              .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
          }
          VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
              Text(hasKey ? AtlasL10n.Settings.API密钥2 :
                (draft.keyOptional ? AtlasL10n.InlineAI.optionalKey : AtlasL10n.Settings.API密钥3))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(draft.missingKey(hasKey: hasKey) ? AtlasPalette.terracotta : AtlasPalette.umber)
            }
            SecureField(draft.keyOptional ? AtlasL10n.InlineAI.optional : AtlasL10n.Settings.输入API密钥, text: $draft.secret)
              .textFieldStyle(.plain)
              .font(AtlasTypeface.code.font(13))
              .padding(.horizontal, 10).padding(.vertical, 7)
              .background(AtlasPalette.paperInset.opacity(0.82), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
              .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                  .strokeBorder(
                    draft.missingKey(hasKey: hasKey) ? AtlasPalette.gold.opacity(0.70) : AtlasPalette.line.opacity(0.55),
                    lineWidth: 0.85
                  )
              }
          }
        }.disabled(testing)
        HStack {
          if hasKey {
            Button(AtlasL10n.Settings.移除已存凭据) {
              do {
                let p = try draft.parsed()
                try Credentials.remove(p)
                hasKey = false
                messageIsError = false
                message = AtlasL10n.Settings.已从钥匙串移除
              } catch { messageIsError = true; message = error.localizedDescription }
            }.buttonStyle(PaperButton(compact: true)).disabled(testing)
          }
          Spacer()
          if testing {
            ProgressView().controlSize(.small)
            Button(AtlasL10n.Common.cancel) {
              testTask?.cancel()
              message = ""
            }.buttonStyle(PaperButton(compact: true))
          } else {
            Button(AtlasL10n.Settings.testAndSave) { requestSave(testFirst: true) }
              .buttonStyle(PaperButton(compact: true))
          }
        }
        if !message.isEmpty {
          HStack(spacing: 6) {
            Image(systemName: messageIsError ? "exclamationmark.triangle.fill" : (testing ? "ellipsis.circle" : "checkmark.circle.fill"))
              .font(.system(size: 12))
              .foregroundStyle(messageIsError ? AtlasPalette.terracotta : AtlasPalette.blueInk)
            Text(message)
              .font(.system(size: 12.5))
              .foregroundStyle(messageIsError ? AtlasPalette.terracotta : AtlasPalette.blueInk)
              .textSelection(.enabled)
          }
          .padding(.horizontal, 10).padding(.vertical, 7)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(
            (messageIsError ? AtlasPalette.terracotta : AtlasPalette.blueInk).opacity(0.08),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
          )
        }
        PaperRule()
        HStack {
          Spacer()
          Button(AtlasL10n.Center.save) { requestSave(testFirst: false) }
            .buttonStyle(PaperButton(primary: true)).disabled(testing)
        }
      }
    }
      .alert(AtlasL10n.Settings.confirmKey, isPresented: $confirmKey) {
        Button(pendingTest ? AtlasL10n.Settings.testAndSave : AtlasL10n.Center.save) {
          if pendingTest { test() } else { save() }
        }
        Button(AtlasL10n.Common.cancel, role: .cancel) {}
      } message: { Text(draft.address) }
      .onAppear {
        guard !draft.dirty else { return }
        let previous = s.defaults.data(forKey: "lastAPIProfile").flatMap {
          try? JSONDecoder().decode(ProviderProfile.self, from: $0)
        }
        tab = s.profile?.isCodexCLI == true ? .codex : (s.profile?.usesAPIKey == true ? .api : .account)
        draft = APIModelDraft(profile: s.profile?.usesAPIKey == true ? s.profile : previous)
        inspect()
      }
      .onChange(of: draft) { before, after in
        if after.dirty || messageIsError { message = "" }
        if before.address != after.address || before.model != after.model || after.secret.isEmpty { inspect() }
      }
      .onDisappear { testTask?.cancel() }
  }
  private func saveConnection(_ profile: ProviderProfile) throws {
    if let current = s.profile, current.usesAPIKey {
      s.defaults.set(try JSONEncoder().encode(current), forKey: "lastAPIProfile")
    }
    try s.saveProfile(profile)
  }
  func inspect() { hasKey = (try? draft.parsed()).map(Credentials.contains) ?? false }
  private func requestSave(testFirst: Bool) {
    if draft.needsKeyConfirmation {
      pendingTest = testFirst
      confirmKey = true
    } else if testFirst { test() }
    else { save() }
  }
  private func test() {
    let snapshot = draft
    testing = true
    messageIsError = false
    message = AtlasL10n.Settings.正在发送测试问题
    testTask = Task { @MainActor in
      defer { testing = false; testTask = nil }
      do {
        draft = try await snapshot.testAndSave(in: s) { profile in
          let key = try snapshot.secret.isEmpty ? Credentials.read(profile) : snapshot.secret
          try await profile.stream(question: AtlasL10n.Settings.仅回答一个字, quote: nil, key: key) { _ in }
          guard draft == snapshot else { throw CancellationError() }
        }
        messageIsError = false
        message = AtlasL10n.Settings.testSaved
      } catch {
        if !Task.isCancelled { messageIsError = true; message = error.localizedDescription }
      }
    }
  }
  func save() {
    do {
      try draft.save(in: s)
      messageIsError = false
      message = AtlasL10n.Center.saved
    } catch { messageIsError = true; message = error.localizedDescription }
  }
}
