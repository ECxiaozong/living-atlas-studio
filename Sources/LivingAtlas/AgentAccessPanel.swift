import AppKit
import AtlasCore
import SwiftUI

struct AgentAccessPanel: View {
  let store: AtlasStore?
  let service: AtlasAgentService
  @ViewState private var enabled = true
  @ViewState private var custom = false
  @ViewState private var codexSkillInstalled = false
  @ViewState private var draft = AtlasAgentGrant()
  @ViewState private var allObjects = false
  @ViewState private var picked: Set<String> = []
  @ViewState private var options: [AtlasStore.AgentObjectOption] = []
  @ViewState private var active = false
  @ViewState private var message = ""
  @ViewState private var cliInstalled = false
  @ViewState private var skillInstalled = false
  @ViewState private var pluginCount = 0
  @ViewState private var installationMessage = ""
  private let installation = AgentInstallation()
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      AtlasSectionCard {
        Toggle(AtlasL10n.Center.auto, isOn: Binding(get: { enabled }, set: { value in
          update { try service.setEnabled(value) }
        })).font(AtlasTypeface.reading.font(17).weight(.medium)).toggleStyle(AtlasSwitchStyle()).accessibilityIdentifier("agent.enabled")
        Label(status, systemImage: active ? "checkmark.circle.fill" : "circle")
          .font(.callout).foregroundStyle(active ? AtlasPalette.sage : AtlasPalette.umber)
      }
      installationSection
      if let store {
        AtlasDisclosureCard(title: AtlasL10n.Center.advanced, icon: "slider.horizontal.3") {
          Toggle(AtlasL10n.Center.override, isOn: Binding(get: { custom }, set: { value in
            update {
              if value { try service.authorize(AtlasAgentGrant(), for: store) }
              else { try service.clearOverride(for: store) }
            }
          })).toggleStyle(AtlasSwitchStyle()).disabled(!enabled)
          if custom {
            AtlasSectionCard(title: AtlasL10n.Settings.读取范围) {
              Toggle(AtlasL10n.Settings.允许读取整个图谱, isOn: $allObjects).toggleStyle(AtlasSwitchStyle())
              if !allObjects {
                if options.isEmpty {
                  Text(AtlasL10n.Settings.当前图谱还没有可授权的内容).font(.caption).foregroundStyle(AtlasPalette.umber)
                } else {
                  Group {
                    VStack(alignment: .leading, spacing: 8) {
                      ForEach(options) { option in
                        Toggle(isOn: Binding(
                          get: { picked.contains(option.id) },
                          set: { if $0 { picked.insert(option.id) } else { picked.remove(option.id) } }
                        )) {
                          HStack(spacing: 6) {
                            Text(option.title)
                            AtlasStamp(title: option.kind)
                          }
                        }
                        .toggleStyle(AtlasCheckRow())
                        .accessibilityLabel(option.kind + " · " + option.title)
                      }
                    }
                  }
                  .padding(8).modifier(AtlasInputWell())
                }
              }
              PaperRule()
              Toggle(AtlasL10n.Settings.可按版本读取历史, isOn: $draft.history).toggleStyle(AtlasSwitchStyle())
            }

            AtlasSectionCard(title: AtlasL10n.Settings.写操作与整理权限) {
              Toggle(AtlasL10n.Settings.创建灵感与画板来源, isOn: $draft.create).toggleStyle(AtlasCheckRow())
              Toggle(AtlasL10n.Settings.提交整理和画板提案, isOn: $draft.propose).toggleStyle(AtlasCheckRow())
              Toggle(AtlasL10n.Settings.应用修改与解决疑问, isOn: $draft.apply).toggleStyle(AtlasCheckRow())
              Toggle(AtlasL10n.Settings.撤回已应用的整理, isOn: $draft.rollback).toggleStyle(AtlasCheckRow())
              Toggle(AtlasL10n.Settings.允许整理时将卡片移出画布, isOn: $draft.removeEntrance).toggleStyle(AtlasCheckRow())
            }

            Button(AtlasL10n.Center.apply) {
              draft.objects = allObjects ? nil : picked
              update { try service.authorize(draft, for: store) }
            }.buttonStyle(PaperButton(primary: true)).accessibilityIdentifier("agent.authorize")
          }
        }.disabled(!enabled)
      }
      if !message.isEmpty { Text(message).font(.callout).foregroundStyle(AtlasPalette.umber) }
    }
    .onAppear { reload(); refreshInstallation() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      refreshInstallation()
    }
  }

  private var status: String {
    if !enabled { return AtlasL10n.Center.autoOff }
    guard store != nil else { return AtlasL10n.Center.noAtlas }
    guard active else { return AtlasL10n.Center.agentUnavailable }
    return custom ? AtlasL10n.Center.autoCustom : AtlasL10n.Center.autoOn
  }

  private func update(_ action: () throws -> Void) {
    do { try action(); message = "" } catch { message = error.localizedDescription }
    reload()
  }

  private func reload() {
    enabled = service.enabled
    guard let store else { return }
    custom = service.hasOverride(for: store)
    let grant = service.permissions(for: store)
    active = grant != nil
    draft = grant ?? AtlasAgentGrant()
    allObjects = draft.objects == nil
    picked = draft.objects ?? []
    options = custom ? ((try? store.agentObjectOptions()) ?? []) : []
  }
  @ViewBuilder private var installationSection: some View {
    AtlasSectionCard(title: AtlasL10n.Settings.外部Agent接入) {
      installationRow(AtlasL10n.Settings.atlas命令行, icon: "terminal",
        status: AgentInstallation.cliPath + "  ·  " + (cliInstalled ? AtlasL10n.Settings.已链接atlas : AtlasL10n.Settings.未安装),
        button: cliInstalled ? AtlasL10n.Settings.重新链接atlas : AtlasL10n.Settings.安装到localbinatlas) {
          install(AtlasL10n.Settings.已链接atlas, using: installation.installCLI)
        }
      PaperRule()
      installationRow(AtlasL10n.Settings.外部AgentSkill, icon: "doc.text",
        status: [("~/.agents/skills/", skillInstalled), ("~/.codex/skills/", codexSkillInstalled)].map {
          $0.0 + "  ·  " + ($0.1 ? AtlasL10n.Center.linkedSkill : AtlasL10n.Settings.未安装)
        }.joined(separator: "\n"),
        button: AtlasL10n.Center.install) {
          install(AtlasL10n.Settings.已安装外部AgentSkill, using: installation.installSkill)
        }
    }
    AtlasSectionCard(title: AtlasL10n.Settings.给CodexClaude的快捷口令) {
      HStack(spacing: 11) {
        VStack(alignment: .leading, spacing: 4) {
          Text(AgentInstallation.prompt).font(AtlasTypeface.reading.font(13)).fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 4)
        Button(AtlasL10n.Settings.复制口令) {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(AgentInstallation.prompt, forType: .string)
          installationMessage = AtlasL10n.Settings.已复制口令
        }.buttonStyle(AtlasChipButtonStyle())
      }
      if !installationMessage.isEmpty {
        Text(installationMessage).font(.system(size: 11)).foregroundStyle(AtlasPalette.umber)
      }
    }
    AtlasSectionCard(title: AtlasL10n.Plugins.title) {
      installationRow(AtlasL10n.Plugins.mcpTitle, icon: "network",
        status: AtlasL10n.Plugins.mcpSubtitle,
        button: AtlasL10n.Plugins.copyMCP) {
          let cli = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/atlas").path
          let json = """
          {
            "mcpServers": {
              "living-atlas": {
                "command": "\(cli)",
                "args": ["mcp"]
              }
            }
          }
          """
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(json, forType: .string)
          installationMessage = AtlasL10n.Plugins.copiedMCP
        }
      PaperRule()
      HStack(spacing: 9) {
        Image(systemName: "puzzlepiece.extension").foregroundStyle(AtlasPalette.gold).frame(width: 17)
        VStack(alignment: .leading, spacing: 3) {
          Text(AtlasL10n.Plugins.localTitle).font(AtlasTypeface.reading.font(15).weight(.medium))
          Text(AtlasL10n.Plugins.discovered(pluginCount)).font(.system(size: 12)).foregroundStyle(AtlasPalette.umber)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 4)
        Button(AtlasL10n.Plugins.openFolder) {
          let dir = LocalPluginRegistry.defaultDirectory
          try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
          NSWorkspace.shared.open(dir)
        }.buttonStyle(PaperButton(compact: true)).fixedSize()
        Button(AtlasL10n.Plugins.installSample) {
          install(AtlasL10n.Plugins.installedSample) {
            _ = try LocalPluginRegistry.installSamplePlugin()
          }
        }.buttonStyle(PaperButton(compact: true)).fixedSize()
      }
    }
  }

  private func installationRow(_ title: String, icon: String, status: String, button: String,
                               action: @escaping () -> Void) -> some View {
    HStack(spacing: 9) {
      Image(systemName: icon).foregroundStyle(AtlasPalette.gold).frame(width: 17)
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(AtlasTypeface.reading.font(15).weight(.medium))
        Text(status).font(.system(size: 12)).foregroundStyle(AtlasPalette.umber)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 4)
      Button(button, action: action).buttonStyle(PaperButton(compact: true)).fixedSize()
    }
  }

  private func refreshInstallation() {
    cliInstalled = installation.hasCLI
    skillInstalled = installation.hasSkill
    codexSkillInstalled = installation.hasCodexSkill
    pluginCount = LocalPluginRegistry.discover().count
  }

  private func install(_ success: String, using operation: () throws -> Void) {
    do {
      try operation()
      installationMessage = success
    } catch {
      installationMessage = error.localizedDescription
    }
    refreshInstallation()
  }

}
