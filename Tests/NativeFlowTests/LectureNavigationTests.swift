import CoreGraphics
import Foundation
import Testing
@testable import LivingAtlas

@Suite struct LectureNavigationTests {
  private typealias Engine = LectureNavigationEngine

  private let question20 = """
    ## 第一问：求 a 的值
    $f'(0) = 0$，所以 $a = 2$。
    ## 第二问：求极值点
    ⑤ 讨论导数的符号和单调区间。
    ## 第三问：是否存在关于 y 轴对称的两个点
    ## 其他解法
    ## 总结
    """

  @Test func question20PillsAndAnchors() {
    let sections = Engine.sections(in: question20)
    #expect(sections.map(\.shortLabel) == ["第一问", "第二问", "第三问", "其他解法", "总结"])
    #expect(sections.map(\.id) == ["sec-0", "sec-1", "sec-2", "sec-3", "sec-4"])
    #expect(sections.map(\.lineIndex) == [0, 2, 4, 5, 6])
    #expect(sections.map(\.stepHints) == [[1], [2], [3], [], []])
    #expect(sections.map(\.keywords) == [["a的值"], ["极值"], ["对称"], [], []])
    #expect(sections == Engine.sections(in: question20))
  }

  @Test func standaloneHeadingsAndFences() {
    let source = """
      # 解析
      **第一问：导数**
      > ````text
      ## 第二问
      ```
      **第三问**
      ````
      ~~~
      【易错分析】
      ~~~

      ### **（二）求极值点** ###
      **其他解法 / 更简单思路**
      【方法总结 / 易错总结】
      【题目分析】
      【思路来源】
      **解题总结**
      【易错分析】
      **第三问**后面是正文
      #### 不在目录
      ## 这是一个超过八个字的标题
      """
    let sections = Engine.sections(in: source.replacingOccurrences(of: "\n", with: "\r\n"))
    #expect(sections.map(\.shortLabel) == ["第一问", "（二）", "其他解法", "总结", "题目分析", "思路来源", "总结", "易错分析", "这是一个超过八个"])
    #expect(sections.map(\.lineIndex) == [1, 11, 12, 13, 14, 15, 16, 17, 20])
    #expect(sections.map(\.level) == [2, 3, 2, 2, 2, 2, 2, 2, 2])
    #expect(sections.map(\.heading).contains("（二）求极值点"))
    #expect(sections.allSatisfy { $0.shortLabel.count <= 8 })
  }

  @Test func mathematicalHintsExcludeFunctionArguments() {
    let source = "### 第一问 (2) ③ 第 6 步 ⑩ 切线、单调、渐近线、焦点、中点、辅助线、交点 $f′(x)$ $f'(4)$"
    let headings = Engine.sections(in: source)
    #expect(headings.first?.stepHints == [1, 2, 3, 6, 10])
    #expect(headings.first?.keywords == ["切线", "单调", "渐近线", "焦点", "中点", "辅助线", "交点", "f'(x)", "f'(4)"])
  }

  private func match(_ lesson: String, solution: String? = nil, checked: [String: Bool] = [:],
                     active: String? = nil, visible: String? = nil, ids: [Int] = []) -> String? {
    let text = solution ?? question20
    return Engine.bestSolutionSection(forLessonMarkdown: lesson, checked: checked, activeStepID: active,
      visibleLessonText: visible, in: Engine.sections(in: text), solutionMarkdown: text, stepIDs: ids)
  }

  @Test func lessonFocusUsesOriginalCheckboxIDsAndOverrides() {
    let lesson = """
      > - [x] 第一问
      ```
      - [ ] 第三问
      ```
      2. [ ] 第 ⑤ 步 / 极值
      + [ ] 第三问 / 对称点
      """
    #expect(match(lesson) == "sec-1")
    #expect(match(lesson, checked: ["1": true]) == "sec-2")
    #expect(match(lesson, checked: ["0": false, "1": true]) == "sec-0")
    #expect(match(lesson, checked: ["1": true, "2": true]) == "sec-2")
    #expect(match(lesson, active: "2") == "sec-2")
    #expect(match(lesson, visible: "关于 y 轴的对称点") == "sec-2")
    #expect(match(lesson, checked: ["4": true], ids: [1, 4, 7]) == "sec-2")
    #expect(match(lesson, active: "4", ids: [1, 4, 7]) == "sec-1")
  }

  @Test func questionWinsOverStepAndKeyword() {
    #expect(match("⑤ (Ⅲ) 求极值") == "sec-2")
    #expect(match("（1）对称点") == "sec-0")
    #expect(match("(Ⅱ) 求 a 的值") == "sec-1")
    #expect(match("第 ⑤ 步") == "sec-1")
    #expect(match("第 ⑤ 步 / 极值", solution: "## 第一问\n## 第二问：极值\n## 第三问") == "sec-1")
    #expect(match("⑥ 求切线", solution: "## 切线\n### 第 6 步\n## 第六问") == "sec-1")
    #expect(match("第二问", solution: "## (Ⅰ)\n## （二）\n## (Ⅲ)") == "sec-1")
  }

  @Test func symbolsAndProportionalFallback() {
    let solution = "## 甲\n$f'(1)$\n## 乙\n$a = 2$\n## 丙\n$f'(0)$"
    #expect(match("代入 a=2", solution: solution) == "sec-1")
    #expect(match("计算 f′(0)", solution: solution) == "sec-2")
    #expect(match("第三问", solution: "正文") == nil)
    let six = Array(repeating: "- [ ] 继续", count: 6).joined(separator: "\n")
    #expect(match(six, active: "3") == "sec-2")
    #expect(match(six, active: "5") == "sec-4")
    #expect(match(six, active: "0") == "sec-0")
  }

  private func review(_ fixture: String) throws -> String {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let file = root.appendingPathComponent("验证/备课质量评测/fixtures/\(fixture).md")
    let source = try String(contentsOf: file, encoding: .utf8)
    return try #require(source.components(separatedBy: "## 评审参考\n").dropFirst().first)
  }

  @Test func derivativeHierarchyAndCleanAnchors() throws {
    let source = try review("02_导数综合压轴")
    let sections = Engine.sections(in: source)
    let primary = Engine.primarySections(in: sections)
    try #require(primary.map(\.shortLabel) == ["第一问", "第二问", "第三问", "其他解法", "总结"])
    #expect(primary.map { Engine.childSteps(of: $0.id, in: sections).count } == [3, 4, 4, 3, 0])
    #expect(primary.allSatisfy { $0.parentID == nil })
    #expect(primary.map(\.isAlternative) == [false, false, false, true, false])
    #expect(sections.count == 19)
    #expect(sections.filter(\.isAlternative).count == 4)
    #expect(primary[2].anchorID == "q3")
    #expect(primary[2].heading == "第三问：比较中点与峰顶")
    let step = try #require(sections.first { $0.anchorID == "compare" })
    #expect(step.parentID == primary[3].id && step.isAlternative)
    let text = LectureMath.solutionText(source, sections: sections)
    #expect(!text.contains("<!--") && !text.contains("{#"))
    #expect(text.contains("**比较方向不能弄反。**"))
    #expect(text.split(separator: "\n").filter { $0.hasPrefix("##") }.count == sections.count)
    #expect(Engine.sections(in: text).map(\.heading) == sections.map(\.heading))
    #expect(LectureMath.lessonText("- [ ] 继续 <!-- sec:q3 -->\n## 标题 {#compare}") == "- [ ] 继续\n## 标题")
  }

  @Test func recurrenceAndBoldNoise() throws {
    let proof = try review("05_新定义递归证明")
    let sections = Engine.sections(in: proof)
    #expect(Engine.primarySections(in: sections).map(\.shortLabel) == ["第一问", "第二问", "总结"])
    #expect(sections.filter { $0.kind == .step }.count == 5)
    let noise = ["【提醒】", "【注意】", "【易错提醒】", "【破题提问】", "【标准得数】", "注意：先验根",
                 "提示：代入", "图 1", "示意图", "【图二】", "第一步：$x^2$", "先看这个结论",
                 "第一问：" + String(repeating: "很", count: 23)] + "。！？，；.!?".map { "第一步\($0)" }
    #expect(Engine.sections(in: noise.map { "**\($0)**" }.joined(separator: "\n")).isEmpty)
  }

  @Test func headingVariantsAndInheritance() throws {
    for label in ["其他解法", "解法二", "解法三", "方法二", "方法三", "另解", "思路二"] {
      let text = """
        **第一问：求值**
        ## (II) 最值
        ## （三）证明
        ## (4)
        ## 5. 求范围
        ## \(label)
        **第一步**
        ## Step 2
        ③ 作辅助线
        ### 代入
        情形一
        情况 2
        步骤 7
        ## 解题总结
        """
      let all = Engine.sections(in: text)
      let primary = Engine.primarySections(in: all)
      try #require(primary.count == 7)
      let children = Engine.childSteps(of: primary[5].id, in: all)
      #expect(children.count == 7 && children.allSatisfy(\.isAlternative))
      #expect(primary[4].stepHints == [5])
      #expect(primary.last?.isAlternative == false)
      let rendered = LectureMath.solutionText(text, sections: all)
      #expect(rendered.contains("### **第一步**\n### Step 2\n### ③ 作辅助线"))
    }
  }

  @Test func primaryBeforeAlternativeUnlessRequested() throws {
    let solution = try review("02_导数综合压轴")
    let sections = Engine.sections(in: solution)
    let primary = Engine.primarySections(in: sections)
    try #require(primary.count == 5)
    for question in ["第三问", "(III)", "(Ⅲ)", "（三）", "(3)"] {
      let lesson = "- [x] 第一问\n- [x] 第二问\n- [ ] \(question) 零点与对称点"
      #expect(match(lesson, solution: solution) == primary[2].id)
      #expect(match(lesson, solution: solution, active: "2") == primary[2].id)
    }
    for cue in ["另解", "方法二", "其他解法", "解法二", "法二"] {
      #expect(match("- [ ] 第三问 \(cue)", solution: solution) == primary[3].id)
    }
    let chapter = "## 第一问\n- [x] 切线\n## 第三问\n- [ ] 讨论零点"
    #expect(match(chapter, solution: solution) == primary[2].id)
    #expect(match("- [ ] 第一问 另解 <!-- sec:q3 -->", solution: solution) == primary[2].id)
    #expect(match("- [ ] 第三问 {#compare}", solution: solution) == sections.first { $0.anchorID == "compare" }?.id)
    #expect(match("- [ ] 第二问", solution: "## 1. 开始\n## 2. 求值") == "sec-1")
  }

  @Test func question20PrimaryDerivationBeatsAlternativeAndProgress() throws {
    let solution = """
      ## 第一问：求参数
      ### 求导
      ## 第二问：讨论极值
      ### 构造辅助函数
      ## 第三问
      ### 对称条件转化
      先设两点坐标。
      ### 化成平方
      整理等式。
      ### 构造辅助函数
      研究单调区间。
      ### 存在性和唯一性证明
      由函数图像数交点。
      ## 另一种讲法
      构造辅助函数，再数交点。
      ### 构造辅助函数
      ### 数交点
      ## 方法总结
      """
    let sections = Engine.sections(in: solution)
    let third = try #require(sections.first { $0.heading == "第三问" })
    let children = Engine.childSteps(of: third.id, in: sections)
    try #require(children.map(\.heading) == ["对称条件转化", "化成平方", "构造辅助函数", "存在性和唯一性证明"])
    let tasks = """
      - [ ] 第 5 步 画对称点
      - [ ] 第 6 步 化成平方
      - [ ] 第 7 步 构造辅助函数
      - [ ] 第 8 步 数交点
      """
    for intro in ["- [x] 第三问", "## 第三问"] {
      let lesson = "- [x] 第一问\n- [x] 第二问\n- [x] 讨论极值\n\(intro)\n\(tasks)"
      let first = intro.hasPrefix("#") ? 3 : 4
      for (i, child) in children.enumerated() {
        #expect(match(lesson, solution: solution, active: String(first + i)) == child.id)
      }
    }
    #expect(match("- [ ] 第三问 第 6 步 化成平方", solution: solution) == children[1].id)
    #expect(match("- [ ] 第三问 第 8 步 数交点", solution: solution) == children[3].id)
    let checklist = "## 第三问\n- [x] 画对称点\n- [x] 化成平方\n- [x] 构造辅助函数\n- [ ] 数交点"
    #expect(match(checklist, solution: solution) == children[3].id)
    #expect(match(checklist, solution: solution, active: "0") == children[0].id)
  }

  @Test func romanChapterWithUnnumberedStepsAndDissimilarTitles() {
    let lesson = """
      - [ ] **Ⅱ　拆导数**
      - [ ] **画符号表**
      - [ ] **Ⅲ　画对称点**
      - [ ] **化成平方**
      - [ ] **用一条曲线统一两种可能**
      - [ ] **数交点**
      """
    let solution = """
      ## 第二问
      ### 1　怎样想到提出指数因子
      ### 2　把两个因子的符号相乘
      ## 第三问
      ### 1　把图形条件翻译成方程
      ### 2　为什么要把分母化成一样
      ### 3　课堂主解法，把两种符号合在一起看
      画符号表
      ### 4　区分存在性和唯一性
      ## 另一种讲法
      数交点
      ## 下次怎样想到这些方法
      化成平方
      """
    for (i, section) in [1,2,4,5,6,7].enumerated() {
      #expect(match(lesson, solution: solution, active: String(i)) == "sec-\(section)")
    }
    let explicit = lesson.replacingOccurrences(of: "拆导数", with: "拆导数 <!-- sec:override -->")
    #expect(match(explicit, solution: solution.replacingOccurrences(of: "下次怎样想到这些方法", with: "小结 <!-- sec:override -->"), active: "0") == "sec-9")
  }

  @Test func alternativeHeadingsAndExplicitRequestsUseSameVocabulary() {
    for cue in ["另一种讲法", "另一种解法", "另外一种思路", "另一种方法", "另一种做法", "换一种思路", "换个思路",
                "其他讲法", "其他思路", "其他方法", "备用解法", "拓展解法", "巧解", "法三", "解法四", "方法 5", "Alternative"] {
      let solution = "## 第三问\n## \(cue)\n### 数交点\n## 方法总结"
      #expect(Engine.sections(in: solution).map(\.isAlternative) == [false, true, true, false])
      #expect(match("- [ ] 第三问 再看\(cue)", solution: solution) == "sec-1")
    }
  }

  @Test func rightAndTopStayAnchoredAcrossScreens() {
    let screen = NSRect(x: -1440, y: 42, width: 1440, height: 860)
    let current = NSRect(x: -460, y: 366, width: 440, height: 520)
    let wide = Engine.anchoredFrame(current: current, targetSize: CGSize(width: 680, height: 620), in: screen)
    #expect(wide.maxX == current.maxX && wide.maxY == current.maxY)
    #expect(wide.minX == current.minX - 240)
    #expect(screen.contains(wide))
    #expect(Engine.anchoredFrame(current: wide, targetSize: current.size, in: screen) == current)
    let corner = NSRect(x: -1440, y: 42, width: 440, height: 520)
    let fitted = Engine.anchoredFrame(current: corner, targetSize: wide.size, in: screen)
    #expect(fitted.origin == screen.origin && fitted.size == wide.size)
    let tiny = NSRect(x: 120, y: -250, width: 310, height: 200)
    #expect(Engine.anchoredFrame(current: current, targetSize: wide.size, in: tiny) == tiny)
  }

  @Test func independentWindowSizesClampOnSaveAndRead() throws {
    let suite = "LectureNavigationTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let memory = Engine.windowSizeMemory(defaults: defaults)
    #expect(memory.size(for: .lesson) == CGSize(width: 440, height: 520))
    #expect(memory.size(for: .solution) == CGSize(width: 680, height: 620))
    let narrow = CGSize(width: 465.5, height: 530)
    let wide = CGSize(width: 735, height: 730)
    memory.save(narrow, for: .lesson)
    memory.save(wide, for: .solution)
    let restored = Engine.windowSizeMemory(defaults: defaults)
    #expect(restored.size(for: .lesson) == narrow)
    #expect(restored.size(for: .solution) == wide)
    memory.save(CGSize(width: -1, height: 5000), for: .lesson)
    #expect(restored.size(for: .lesson) == CGSize(width: 380, height: 900))
    #expect(restored.size(for: .solution) == wide)
    defaults.set([2000.0, 0.0], forKey: "presenter.size.solution.v1")
    #expect(restored.size(for: .solution) == CGSize(width: 960, height: 380))
    defaults.set("bad", forKey: "presenter.size.lesson.v1")
    #expect(restored.size(for: .lesson) == CGSize(width: 440, height: 520))
    memory.save(CGSize(width: CGFloat.nan, height: CGFloat.infinity), for: .solution)
    #expect(restored.size(for: .solution) == CGSize(width: 680, height: 620))
  }
}
