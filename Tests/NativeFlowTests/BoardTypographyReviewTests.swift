import AppKit
import AtlasCore
import ScreenCaptureKit
import SwiftUI
import Testing
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct BoardTypographyReviewTests {
  private let harness = BoardOfficeTests()

  private func captureRetina(_ window: NSWindow, _ filename: String) async throws {
    guard let directory = ProcessInfo.processInfo.environment["ATLAS_V25_A1_SHOTS"] else { return }
    if #available(macOS 14.4, *), let content = try? await SCShareableContent.currentProcess,
      let target = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) {
      let config = SCStreamConfiguration()
      config.ignoreShadowsSingleWindow = true
      config.showsCursor = false
      config.width = Int(window.frame.width * 2)
      config.height = Int(window.frame.height * 2)
      let filter = SCContentFilter(desktopIndependentWindow: target)
      if let frame = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
        let data = try #require(NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:]))
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(filename + ".png"), options: .atomic)
        print("v25-A1 ScreenCaptureKit · " + filename)
        return
      }
    }
    try harness.capture(window, filename, environment: "ATLAS_V25_A1_SHOTS")
    print("v25-A1 NSWindow · " + filename)
  }

  @Test func cardInlineMarkdownAndWenkaiDualWeightReview() async throws {
    let previousRaw = UserDefaults.standard.string(forKey: AtlasTypeface.readingStyleKey)
    UserDefaults.standard.removeObject(forKey: AtlasTypeface.readingStyleKey)
    BoardInlineAttributedCache.clear()
    defer {
      if let previousRaw {
        UserDefaults.standard.set(previousRaw, forKey: AtlasTypeface.readingStyleKey)
      } else {
        UserDefaults.standard.removeObject(forKey: AtlasTypeface.readingStyleKey)
      }
      BoardInlineAttributedCache.clear()
    }

    #expect(AtlasTypeface.readingStyle == .wenkai)
    let wenkaiRegular = AtlasTypeface.reading.native(15, weight: .regular)
    let wenkaiMedium = AtlasTypeface.reading.native(15, weight: .semibold)
    #expect(wenkaiRegular.fontName == "LXGWWenKaiLite-Regular")
    #expect(wenkaiMedium.fontName == "LXGWWenKaiLite-Medium")
    #expect(AtlasTypeface.code.native(13).fontName == "FiraCode-Regular")
    AtlasTypeface.readingStyle = .modern
    let modernFont = AtlasTypeface.reading.native(15, weight: .semibold)
    #expect(!modernFont.fontName.contains("LXGWWenKai"))
    AtlasTypeface.readingStyle = .wenkai
    BoardInlineAttributedCache.clear()

    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let markdown = """
      # 核心定位与主角标尺

      ## 核心方向
      - 玩法定位：二维横版深海迷宫探索解谜，平台跳跃承担轻挑战，难度来自**观察与思考而非考手速**（知道答案后无需反复练手、无像素级精准跳、无极短窗口、失败可快速重试）。 #核心 #已定稿
      - 设计总逻辑：定义生物的物理行为，而非规定能力的用途；首版能力收敛至 **手枪虾 + 河豚 + 章鱼**，让多解与知识锁自然涌现。 #核心 #已定稿
      - 能力叠加与视觉表现：三项能力获得后可单用也允许同时叠加（无需硬性连招，允许熟练玩家非常规逃课）；能力**只在发动时表现**，无需永久挂上器官（虾/章鱼局部显现或替身法身虚影；**河豚是例外**，整体鼓起为气球态），彻底否决“换皮/缝合怪”。 #核心 #已定稿
      - 美术反差原则：**「可爱来自主角小水獭，不安来自环境对它的反应」**——保持小水獭圆润可读，用背景会跟随视线的巨大眼睛、骨头、骷髅、壁画、牙齿入口与受污染光色制造不安。 #核心 #已定稿

      ## 移动与标尺
      - 主角形象与三层高度标尺：暂定极简可爱像素小水獭（基准占格约 `1x1`），保留完整本体与推箱能力；关卡建立三层高度标尺：**本体低台（~3 格）→ 跳+虾向下打空气（~6 格）→ 河豚乘气流高处**。 #已定稿
      - 起步移动与基础动作（已校正）：修正早期「内核无推力」旧案——小水獭开局即可**左右行走、普通跳跃约 3 格（不支持二段跳，区分“跳起 3 格”与“站上 2 格高台”）、并可推普通箱子**。 #已定稿 #核心
      - 取消憋气条与氧气瓶：坚决不设~~氧气倒计时与氧气瓶道具~~，保障玩家停下来观察环境与思考解法的从容节奏。 #已定稿 #砍项
      - 跳跃标尺拍板：普通跳跃定为约 3 格、无二段跳，与虾反冲（打空气 `3` / 打陆上实体 `5`）形成清晰可感知的高度阶梯，最终数值连同碰撞体与台沿白盒微调。 #已定稿
      """

    try f.authorize()
    _ = try f.call(["board", "create", "--title", "深海迷宫探索", "--markdown", "-", "--apply"], input: markdown)
    let boardID = try f.store.activeCanvasID()
    let boardStore = f.store.canvas(boardID)
    try f.session.switchCanvas(boardID)
    // Verify HTML export renders <strong> and <code> rather than raw ** or `
    let exporter = try BoardShareExporter(boardStore)
    let htmlURL = f.root.appendingPathComponent("whale.html")
    try await exporter.html(to: htmlURL, selected: Set(exporter.plan.sections.map(\.id)))
    let html = try String(contentsOf: htmlURL, encoding: .utf8)
    #expect(html.contains("<strong>观察与思考而非考手速</strong>"))
    #expect(html.contains("<strong>「可爱来自主角小水獭，不安来自环境对它的反应」</strong>"))
    #expect(html.contains("<code>1x1</code>"))
    #expect(html.contains("<del>氧气倒计时与氧气瓶道具</del>"))
    #expect(!html.contains("**观察与思考"))

    f.session.area = .overview
    let window = NSWindow(
      contentRect: CGRect(x: 24, y: 30, width: 1280, height: 860),
      styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.contentView = NSHostingView(
      rootView: Workspace()
        .environmentObject(f.session)
        .defaultAppStorage(f.defaults)
        .preferredColorScheme(.light)
        .ignoresSafeArea(.container, edges: .top)
    )
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window, 700)
    try await captureRetina(window, "01-霞鹜文楷双字重与Markdown排版")
  }
}
