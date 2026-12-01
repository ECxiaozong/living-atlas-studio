import AtlasCore
import SwiftUI

struct ModelSettings: View {
  @EnvironmentObject var s: Session
  enum Tab { case account, api, codex }
  @ViewState private var tab: Tab = .account
  @AppStorage("lastAPIProfile") private var lastAPIProfile = Data()
  @ViewState private var address = ""
  @ViewState private var model = ""
  @ViewState private var secret = ""
  @ViewState private var message = ""
  @ViewState private var messageIsError = false
  @ViewState private var hasKey = false
  @ViewState private var testing = false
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
      if tab == .account {
        SubscriptionSettings(onSave: saveConnection)
      } else if tab == .codex {
        CodexCLISettings(onSave: saveConnection)
      } else {
        VStack(alignment: .leading, spacing: 5) {
          Text(AtlasL10n.Settings.服务地址).font(.system(size: 11.5, weight: .medium)).foregroundStyle(AtlasPalette.umber)
          TextField(AtlasL10n.Center.apiAddress, text: $address)
            .textFieldStyle(.plain)
            .font(AtlasTypeface.code.font(13))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(AtlasPalette.paperInset.opacity(0.82), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
        }
        VStack(alignment: .leading, spacing: 5) {
          Text(AtlasL10n.Settings.模型).font(.system(size: 11.5, weight: .medium)).foregroundStyle(AtlasPalette.umber)
          TextField(AtlasL10n.Settings.模型标识, text: $model)
            .textFieldStyle(.plain)
            .font(AtlasTypeface.code.font(13))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(AtlasPalette.paperInset.opacity(0.82), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.8) }
        }
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 6) {
            Text(hasKey ? AtlasL10n.Settings.API密钥2 : AtlasL10n.Settings.API密钥3)
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(hasKey ? AtlasPalette.umber : AtlasPalette.terracotta)
          }
          SecureField(AtlasL10n.Settings.输入API密钥, text: $secret)
            .textFieldStyle(.plain)
            .font(AtlasTypeface.code.font(13))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(AtlasPalette.paperInset.opacity(0.82), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                  (!hasKey && secret.isEmpty) ? AtlasPalette.gold.opacity(0.70) : AtlasPalette.line.opacity(0.55),
                  lineWidth: 0.85
                )
            }
        }
        HStack {
          if hasKey {
            Button(AtlasL10n.Settings.移除已存凭据) {
              do {
                let p = try parsed()
                try Credentials.remove(p)
                hasKey = false
                secret = ""
                messageIsError = false
                message = AtlasL10n.Settings.已从钥匙串移除
              } catch { messageIsError = true; message = error.localizedDescription }
            }.buttonStyle(PaperButton(compact: true))
          }
          Spacer()
          if testing { ProgressView().controlSize(.small) }
          Button(AtlasL10n.Settings.测试连接) { test() }
            .buttonStyle(PaperButton(compact: true))
            .disabled(testing)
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
          Button(AtlasL10n.Center.save) { save() }.buttonStyle(PaperButton(primary: true))
        }
      }
    }
      .onAppear {
        let currentAPI =
          s.profile.flatMap { $0.usesAPIKey ? $0 : nil }
          ?? (try? JSONDecoder().decode(ProviderProfile.self, from: lastAPIProfile))
        tab = s.profile?.isCodexCLI == true ? .codex : (s.profile?.usesAPIKey == true ? .api : .account)
        address = currentAPI?.endpoint.absoluteString ?? "https://api.deepseek.com"
        model = currentAPI?.model ?? "deepseek-flash"
        inspect()
      }
      .onChange(of: tab) { _, _ in testTask?.cancel() }
      .onChange(of: address) { _, _ in
        testTask?.cancel()
        message = ""
        secret = ""
        inspect()
      }
      .onChange(of: model) { _, _ in
        testTask?.cancel()
        message = ""
        inspect()
      }
      .onDisappear {
        testTask?.cancel()
        secret = ""
      }
  }
  private func saveConnection(_ profile: ProviderProfile) throws {
    if let current = s.profile, current.usesAPIKey { lastAPIProfile = try JSONEncoder().encode(current) }
    try s.saveProfile(profile)
  }
  func parsed() throws -> ProviderProfile { try ProviderProfile(address: address, model: model) }
  func inspect() { hasKey = (try? parsed()).map(Credentials.contains) ?? false }
  func test() {
    testTask?.cancel()
    do {
      let p = try parsed()
      let key = try secret.isEmpty ? Credentials.read(p) : secret
      testing = true
      messageIsError = false
      message = AtlasL10n.Settings.正在发送测试问题
      testTask = Task { @MainActor in
        defer { testing = false }
        do {
          try await p.stream(question: AtlasL10n.Settings.仅回答一个字, quote: nil, key: key) { _ in }
          if !Task.isCancelled { messageIsError = false; message = AtlasL10n.Settings.连接成功 }
        } catch { if !Task.isCancelled { messageIsError = true; message = error.localizedDescription } }
      }
    } catch { messageIsError = true; message = error.localizedDescription }
  }
  func save() {
    do {
      let p = try parsed()
      if !secret.isEmpty { try Credentials.replace(secret, for: p) }
      lastAPIProfile = try JSONEncoder().encode(p)
      try s.saveProfile(p)
      messageIsError = false
      message = AtlasL10n.Center.saved
    } catch { messageIsError = true; message = error.localizedDescription }
  }
}
