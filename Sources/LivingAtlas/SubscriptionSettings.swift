import AppKit
import AtlasCore
import SwiftUI

struct SubscriptionSettings: View {
  @EnvironmentObject private var session: Session
  let onSave: (ProviderProfile) throws -> Void
  @ViewState private var accounts = [SubscriptionAccount]()
  @ViewState private var selected = ""
  @ViewState private var catalog = [PlanModel]()
  @ViewState private var model = "gpt-5.4"
  @ViewState private var customModel = false
  @ViewState private var authorizing = false
  @ViewState private var operation: Task<Void, Never>?
  @ViewState private var message = ""
  private let service = SubscriptionService.shared
  private var account: SubscriptionAccount? { accounts.first { $0.id == selected } }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      AtlasSectionCard {
        HStack(spacing: 12) {
          Image(systemName: "person.crop.circle").font(.system(size: 30, weight: .light))
            .foregroundStyle(AtlasPalette.blueInk)
          VStack(alignment: .leading, spacing: 4) {
            Text(account?.label ?? AtlasL10n.Center.account).font(AtlasTypeface.reading.font(20))
            Text(account == nil ? AtlasL10n.Center.loginHint : AtlasL10n.Center.accountHint)
              .font(.callout).foregroundStyle(AtlasPalette.umber).fixedSize(horizontal: false, vertical: true)
          }
        }
        PaperRule()
        if authorizing {
          HStack {
            ProgressView().controlSize(.small)
            Text(AtlasL10n.Center.waiting)
            Spacer()
            Button(AtlasL10n.Center.cancel) { operation?.cancel() }.buttonStyle(PaperButton(compact: true))
          }
        } else {
          HStack {
            Button(account == nil ? AtlasL10n.Center.connect : AtlasL10n.Center.reauthorize) {
              perform(login: true) {
                let saved = try await service.signIn(account: account, requestConsent: account != nil) {
                  NSWorkspace.shared.open($0)
                }
                accounts = await service.accounts()
                selected = saved.id
                guard try await service.permitsInference(account: saved.id) else {
                  message = AtlasL10n.Center.needsConsent
                  return
                }
                try onSave(ProviderProfile(subscriptionAccount: saved.id, model: model))
                message = AtlasL10n.Center.saved
              }
            }.buttonStyle(PaperButton(primary: true))
            if let account {
              Button(AtlasL10n.Center.logout) {
                perform {
                  let remote = try await service.signOut(account: account.id)
                  if session.profile?.subscriptionAccount == account.id {
                    session.profile = nil
                    session.defaults.removeObject(forKey: "modelProfile")
                  }
                  accounts = await service.accounts()
                  selected = accounts.first?.id ?? ""
                  message = remote ? AtlasL10n.Center.signedOut : AtlasL10n.Center.localLogout
                }
              }.buttonStyle(PaperButton(compact: true)).disabled(!session.active.isEmpty)
            }
          }.disabled(operation != nil)
        }
      }
      if accounts.count > 1 {
        Picker(AtlasL10n.Center.account, selection: $selected) {
          ForEach(accounts) { Text($0.label).tag($0.id) }
        }.disabled(operation != nil)
      }
      AtlasSectionCard(title: AtlasL10n.Center.modelChoice) {
        if !catalog.isEmpty {
          Menu(AtlasL10n.Center.availableModels) {
            ForEach(catalog) { entry in Button(entry.display_name) { model = entry.slug; customModel = !["gpt-5.4", "gpt-5-mini"].contains(model) } }
          }
        }
        HStack {
          ForEach(["gpt-5.4", "gpt-5-mini"], id: \.self) { slug in
            AtlasPillOption(title: slug, selected: !customModel && model == slug) { model = slug; customModel = false }
          }
          AtlasPillOption(title: AtlasL10n.Center.custom, selected: customModel) { customModel = true }
        }
        if customModel {
          AtlasTextField(AtlasL10n.Settings.模型标识, text: $model)
        }
        if let account {
          HStack {
            Button(AtlasL10n.Settings.测试连接) {
              perform {
                message = AtlasL10n.Center.connectionTest
                let profile = try ProviderProfile(subscriptionAccount: account.id, model: model)
                try await profile.stream(question: AtlasL10n.Center.testQuestion, quote: nil, key: nil) { _ in }
                message = AtlasL10n.Settings.连接成功
              }
            }.buttonStyle(PaperButton(compact: true))
            Button(AtlasL10n.Center.save) {
              do {
                try onSave(ProviderProfile(subscriptionAccount: account.id, model: model))
                message = AtlasL10n.Center.saved
              } catch { message = error.localizedDescription }
            }.buttonStyle(PaperButton(compact: true))
          }
        }
      }.disabled(operation != nil)
      if !message.isEmpty { Text(message).font(.callout).textSelection(.enabled) }
    }
    .task {
      accounts = await service.accounts()
      selected = session.profile?.subscriptionAccount ?? accounts.first?.id ?? ""
      if session.profile?.subscriptionAccount != nil { model = session.profile?.model ?? model }
      customModel = !["gpt-5.4", "gpt-5-mini"].contains(model)
    }
    .task(id: selected) {
      catalog = []
      guard !selected.isEmpty else { return }
      do {
        let models = try await service.models(account: selected)
        try Task.checkCancellation()
        catalog = models
      } catch {
        if !Task.isCancelled { message = error.localizedDescription }
      }
    }
    .onDisappear { operation?.cancel() }
  }

  private func perform(login: Bool = false, _ action: @escaping @MainActor () async throws -> Void) {
    authorizing = login
    message = ""
    operation = Task { @MainActor in
      defer { authorizing = false; operation = nil }
      do { try await action() }
      catch { if !Task.isCancelled { message = error.localizedDescription } }
    }
  }
}
