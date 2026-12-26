import AtlasIPC
import Foundation
import Testing
import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct LectureInlineDiagramTests {
  private func close(_ expression: String, _ x: Double, _ expected: Double) throws {
    let value = try #require(MathExpr(expression)?.evaluate(x: x))
    #expect(abs(value - expected) < 1e-10)
  }

  @Test func localArithmetic() throws {
    try close("(x+2)*e^(-x)", 1, 3 / exp(1.0))
    try close("(x+2)e^(-x)", -1, exp(1.0))
    try close("|2-x|", 3.5, 1.5)
    try close("2|x+|x||", 2, 8)
    try close("|x||x-1|", -2, 6)
    try close("sin(2x)+cos(x)", .pi / 4, 1 + sqrt(0.5))
    try close("ln(x)/x", exp(1.0), exp(-1.0))
    try close("2sin(pi/2)+cos(π)+tan(0)", 0, 1)
    try close("log(exp(2))+log10(100)", 0, 4)
    try close("floor(1.9)+ceil(.2)+sign(-7)+abs(-1)", 0, 2)
    try close("2(x+1)(x-1)+sqrt(9)", 2, 9)
    try close("-2^2 + 2^-2 + 2^3^2", 0, 508.25)
    try close("2e^x + 2.5E-2", 0, 2.025)
  }

  @Test func rejectUnsafeOrUndefinedMath() {
    for bad in ["sqrt(-1)", "ln(-1)", "log10(0)", "1/0", "0^-1", "(-1)^.5", "exp(999)^0", "tan(pi/2)"] {
      #expect(MathExpr(bad)?.evaluate(x: 0) == nil)
    }
    #expect(MathExpr("x")?.evaluate(x: .infinity) == nil)
    let nested = String(repeating: "(", count: 40) + "x" + String(repeating: ")", count: 40)
    for bad in ["", "x;alert(1)", "window.x", "<script>", "1..2", "1 2", "x+",
                "sin x", "unknown(x)", "|x", "x)", "x^", "1e999", nested,
                String(repeating: "-", count: 80) + "1", String(repeating: "x+", count: 32) + "1",
                String(repeating: "x^", count: 32) + "1", String(repeating: " ", count: 240) + "1"] {
      #expect(MathExpr(bad) == nil)
    }
  }

  @Test func question20CurvesAndAxes() throws {
    let diagram = try LectureInlineDiagram(#"""
      {"axes":true,"equalAspect":false,"xRange":[-2,5],"yRange":[-1,5],"items":[
        {"kind":"curve","expr":"(x+2)e^(-x)","domain":[-2,5],"color":"blue","label":"f"},
        {"kind":"curve","expr":"|2-x|","samples":280,"domain":[-2,5],"color":"red","dashed":true,"label":"g"}
      ]}
      """#)
    let svg = diagram.renderSVG()
    #expect(svg.contains("viewBox=\"0 0 560 320\""))
    #expect(svg.contains("<marker ") && svg.contains("stroke-dasharray"))
    #expect(svg.contains("#79C5FF") && diagram.renderSVG(dark: false).contains("#1971C2"))
    let (marks, bounds) = diagram.sketchElements()
    #expect(marks.allSatisfy { $0.isValid && $0.roughness == 0 && bounds.contains($0.geometryBounds) })
    #expect(marks.filter { $0.kind == .arrow }.count == 2)
    #expect(Set(marks.compactMap(\.text)) == Set(["x", "y", "O", "f", "g"]))
    let lines = marks.filter { $0.kind == .line }
    try #require(lines.count == 2)
    #expect(lines[0].ink == .ocean && lines[0].points.count > 100)
    #expect(lines[1].ink == .red && lines[1].strokeStyle == .dashed)
    #expect(lines[0].points.first?.y == lines[1].points.map(\.y).max())
    #expect(lines[0].geometryBounds.minY < lines[0].points[0].y)
  }

  @Test func question14PiecewiseEndpoints() throws {
    let diagram = try LectureInlineDiagram(#"""
      {"items":[{"kind":"piecewise","color":"green","pieces":[
        {"expr":"x+2","domain":[-2,0],"openRight":true},
        {"expr":"x^2-1","domain":[0,2],"openLeft":false,"openRight":true}
      ]}]}
      """#)
    let svg = diagram.renderSVG(dark: false)
    #expect(svg.components(separatedBy: "<circle ").count - 1 == 4)
    #expect(svg.components(separatedBy: "fill=\"#FFFCE8\"").count - 1 == 2)
    let marks = diagram.sketchElements().marks
    #expect(marks.allSatisfy { $0.isValid && $0.ink == .green })
    let dots = marks.filter { $0.kind == .ellipse }
    #expect(dots.filter(\.filled).count == 2)
    #expect(dots.filter { !$0.filled }.count == 2)
    let branches = marks.filter { $0.kind == .line }
    try #require(branches.count == 2)
    #expect(branches[0].geometryBounds.maxX < branches[1].geometryBounds.minX)
  }

  @Test func question16PyramidStepsKeepRegistration() throws {
    let diagram = try LectureInlineDiagram(#"""
      {"items":[{"kind":"line","points":[[0,0],[4,0],[5,1],[1,1],[0,0]]}],
       "steps":[
         {"label":"SAB","items":[{"kind":"line","points":[[0,0],[2,4],[4,0]]}]},
         {"label":"SCD","items":[{"kind":"line","points":[[1,1],[2,4],[5,1]]}]},
         {"label":"AC","items":[{"kind":"line","points":[[0,0],[5,1]],"dashed":true}]},
         {"label":"SH","items":[{"kind":"line","points":[[2,4],[2,0]],"dashed":true,"color":"amber"}]}
       ]}
      """#)
    #expect(diagram.steps?.map(\.label) == ["SAB", "SCD", "AC", "SH"])
    let all = diagram.sketchElements().marks
    #expect(all.count == 5 && all.last?.ink == .brass)
    #expect(all.allSatisfy { $0.isValid && $0.roughness == 0 })
    for k in 0...3 {
      let active = diagram.sketchElements(step: k).marks
      #expect(active.map(\.points) == all.prefix(k + 2).map(\.points))
      #expect(diagram.renderSVG(step: k).components(separatedBy: "<polyline ").count - 1 == k + 2)
    }
    #expect(diagram.sketchElements(step: .min).marks.count == 1)
    #expect(diagram.sketchElements(step: .max).marks.count == 5)
  }

  @Test func question19ShadedTriangles() throws {
    let diagram = try LectureInlineDiagram(#"""
      {"items":[
        {"kind":"polygon","points":[[0,0],[3,0],[0,3]],"color":"purple"},
        {"kind":"region","points":[[3,0],[3,3],[0,3]],"color":"blue","fillOpacity":0.35,"dashed":true}
      ]}
      """#)
    let svg = diagram.renderSVG()
    #expect(svg.components(separatedBy: "<polygon ").count == 3)
    #expect(svg.contains("fill-opacity=\"0.18\"") && svg.contains("fill-opacity=\"0.35\""))
    let marks = diagram.sketchElements().marks
    #expect(marks.allSatisfy { $0.isValid && $0.effectiveFill == .solid })
    let outlines = marks.filter { $0.kind == .line }
    #expect(outlines.count == 2 && outlines.allSatisfy { $0.points.first == $0.points.last })
    #expect(outlines.first?.strokeHex == "#7950C9")
    let fills = marks.filter { $0.isHighlighter == true }
    #expect(fills.map(\.strokeOpacity) == [0.18, 0.35])
    #expect(fills.allSatisfy { !CanvasSketchGeometry.compile($0).stroke.isEmpty })
  }

  @Test func splitAndClipAtPoles() throws {
    for (expr, count) in [("1/x", 100), ("1/(x-0.001)", 101)] {
      let json = #"{"xRange":[-1,1],"yRange":[-3,3],"items":[{"kind":"curve","expr":"\#(expr)","samples":\#(count),"domain":[-1,1]}]}"#
      let diagram = try LectureInlineDiagram(json)
      let marks = diagram.sketchElements().marks
      try #require(marks.count == 2)
      #expect(marks[0].geometryBounds.maxX < marks[1].geometryBounds.minX)
      #expect(marks.allSatisfy { $0.isValid && $0.geometryBounds.minY >= 27.99 && $0.geometryBounds.maxY <= 252.01 })
      #expect(diagram.renderSVG().components(separatedBy: "<polyline ").count - 1 == 2)
    }
    let empty = try LectureInlineDiagram(#"{"items":[{"kind":"curve","expr":"sqrt(x)","domain":[-2,-1]}]}"#)
    #expect(empty.sketchElements().marks.isEmpty && empty.sketchElements().bounds == .zero)
    #expect(!empty.renderSVG().lowercased().contains("nan"))
  }

  @Test func circlesArrowAndPolynomial() throws {
    let diagram = try LectureInlineDiagram(#"""
      {"items":[
        {"kind":"circle","center":[0,0],"radius":2,"fill":true},
        {"kind":"circle","points":[[0,0],[0,2]],"dashed":true},
        {"kind":"arrow","points":[[-1,1],[0,0],[2,2]],"width":3},
        {"kind":"polynomial","points":[[-2,0],[2,0]],"coefficients":[-1,0,1]},
        {"kind":"dot","points":[[0,-1]],"label":"V"}
      ]}
      """#)
    let marks = diagram.sketchElements().marks
    try #require(marks.count == 6)
    #expect(marks.allSatisfy { $0.isValid })
    #expect(marks[0].filled && marks[0].points == marks[1].points)
    #expect(marks[0].geometryBounds.width == marks[0].geometryBounds.height)
    #expect(marks[2].kind == .arrow && marks[2].points.count == 3 && marks[2].strokeWidth == 3)
    let curve = marks[3].points
    #expect(curve[curve.count / 2].cgPoint == marks[4].labelCenter)
    #expect(marks[5].text == "V")
    #expect(Set(marks.map(\.id)).isDisjoint(with: diagram.sketchElements().marks.map(\.id)))
  }

  @Test func viewportResamplesAndClipsWithoutAddingEndpoints() throws {
    let diagram = try LectureInlineDiagram(#"""
      {"xRange":[-1,1],"yRange":[-1,2],"equalAspect":false,"items":[
        {"kind":"piecewise","pieces":[{"domain":[-1000000,1000000],"expr":"x^2"}]},
        {"kind":"circle","center":[0,1],"radius":0.001},
        {"kind":"line","points":[[-4,0],[4,0]]}
      ]}
      """#)
    let marks = diagram.sketchElements(targetWidth: 400, targetHeight: 300).marks
    try #require(marks.count == 3)
    #expect(marks[0].points.count > 100)
    #expect(marks[0].geometryBounds.width == 344 && marks[2].geometryBounds.width == 344)
    #expect(marks.allSatisfy { $0.isValid && $0.kind != .ellipse })
    let odd = try LectureInlineDiagram(#"{"items":[{"kind":"curve","domain":[-1,1],"expr":"1/x","samples":101}]}"#)
    #expect(odd.sketchElements().marks.count == 2)
    let bounded = try LectureInlineDiagram(#"{"items":[{"kind":"curve","domain":[0,1],"expr":"x","samples":999999999}]}"#)
    #expect(bounded.sketchElements().marks.first?.points.count == 1025)
  }

  @Test func svgIsEscapedXML() throws {
    let diagram = try LectureInlineDiagram(#"""
      {"title":"A&B","caption":"</desc><script>alert(1)</script>","items":[
        {"kind":"label","points":[[0,0]],"text":"<script> & \"Q\" 'p' \u0000 \uffff"},
        {"kind":"arrow","points":[[0,0],[1,1]]}
      ]}
      """#)
    let svg = diagram.renderSVG(width: 920, height: 480)
    #expect(svg.contains("viewBox=\"0 0 920 480\""))
    #expect(svg.contains("&lt;script&gt; &amp; &quot;Q&quot; &apos;p&apos;"))
    #expect(!svg.contains("<script") && !svg.contains("onclick=") && !svg.contains("href="))
    #expect(!svg.contains("url(http") && !svg.contains("javascript:"))
    #expect(XMLParser(data: Data(svg.utf8)).parse())
    #expect(XMLParser(data: Data(diagram.renderSVG(width: .nan, height: .infinity).utf8)).parse())
  }

  @Test func invalidSchemaAndResourceLimits() {
    let dot = #"{"kind":"dot","points":[[0,0]]}"#
    let items = Array(repeating: dot, count: 120).joined(separator: ",")
    let full = #"{"items":[\#(items)]}"#
    #expect((try? LectureInlineDiagram(full)) != nil)
    let overflow = #"{"items":[\#(items)],"steps":[{"label":"A","items":[\#(dot)]}]}"#
    for bad in [overflow, full + String(repeating: " ", count: 128 * 1024),
                #"{"items":[{"kind":"curve","domain":[0,1],"expr":"alert(x)"}]}"#,
                #"{"items":[{"kind":"dot","points":[[0,1]],"color":"url(bad)"}]}"#,
                #"{"items":[{"kind":"circle","center":[1],"radius":1}]}"#,
                #"{"items":[{"kind":"line","points":[[1,2]]}]}"#,
                #"{"items":[{"kind":"polygon","points":[[0,0],[1,2]]}]}"#,
                #"{"items":[{"kind":"piecewise","pieces":[{"expr":"x","domain":[1,0]}]}]}"#,
                #"{"items":[{"kind":"polynomial","coefficients":[0,0,0,0,0,0,0,1],"points":[[0,0],[1,0]]}]}"#,
                #"{"xRange":[1,1],"items":[\#(dot)]}"#] {
      #expect((try? LectureInlineDiagram(bad)) == nil)
    }
  }


  @Test func markdownRoundTripAndFenceIsolation() throws {
    let json = #"{"items":[{"kind":"dot","points":[[1,2]]}]}"#
    let block = "```atlas-diagram\n\(json)\n```"
    let latex = #"$f(x)=\frac{\ln x}{x}$"#
    let markdown = "Intro\n\(block)\n\(latex)\n\(block)\nEnd"
    let parsed = LectureInlineDiagram.extract(from: markdown)
    #expect(parsed.markdown == "Intro\n\n@@ATLAS_DIAGRAM_0@@\n\n\(latex)\n\n@@ATLAS_DIAGRAM_1@@\n\nEnd")
    #expect(parsed.diagrams.map(\.id) == [0, 1])
    #expect(parsed.diagrams.allSatisfy { parsed.markdown.contains($0.marker) && $0.diagram.items.count == 1 })
    let invalid = "```atlas-diagram\nbad json\n```"
    let nested = "````md\n\(block)\n````\n~~~text\n\(block)\n~~~"
    let unchanged = LectureInlineDiagram.extract(from: nested)
    #expect(unchanged.diagrams.isEmpty && unchanged.markdown == nested)
    let mixed = nested + "\n" + invalid + "\n" + block
    let safe = LectureInlineDiagram.extract(from: mixed)
    #expect(safe.markdown.hasPrefix(nested + "\n\n> @@ATLAS_INVALID_DIAGRAM@@\n\n"))
    #expect(!safe.markdown.contains("bad json"))
    #expect(safe.diagrams.map(\.id) == [0])
    let reports = LectureInlineDiagram.validateMarkdown(mixed)
    #expect(reports.map(\.index) == [0, 1])
    #expect(reports.map(\.valid) == [false, true])
    let collision = "@@ATLAS_DIAGRAM_0@@\r\n" + block.replacingOccurrences(of: "\n", with: "\r\n")
    let result = LectureInlineDiagram.extract(from: collision)
    #expect(result.diagrams.first?.marker == "@@ATLAS_DIAGRAM_1@@")
    #expect(result.markdown.hasPrefix("@@ATLAS_DIAGRAM_0@@\r\n\r\n"))
    let unfinished = "```atlas-diagram\n" + json
    #expect(!LectureInlineDiagram.extract(from: unfinished).markdown.contains(json))
    #expect(LectureInlineDiagram.validateMarkdown(unfinished).first?.errors.first?.code == "unclosed_fence")
  }

  @Test func referenceExamples() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let file = root.appendingPathComponent("Resources/Skills/living-atlas-lecture/references/math-diagram.md")
    let source = try String(contentsOf: file, encoding: .utf8)
    let examples = source.components(separatedBy: "```json\n").dropFirst()
    try #require(examples.count == 7)
    for (i, body) in examples.enumerated() {
      let raw = try #require(body.components(separatedBy: "\n```").first)
      let report = LectureInlineDiagram.validateJSON(raw, index: i)
      #expect(report.index == i && report.valid, "Example \(i + 1): \(report.errors)")
      #expect(report.errors.isEmpty && report.warnings.isEmpty)
      #expect(report.svgBytes > 0 && report.sketchCount > 0)
      let diagram = try LectureInlineDiagram(raw)
      #expect(report.svgBytes == diagram.renderSVG(width: 560, height: 340).utf8.count)
      #expect(report.sketchCount == diagram.sketchElements().marks.count)
      #expect(report.stepCount == (i == 5 ? 3 : 0))
    }
  }

  @Test func preflightErrorsAndLocations() throws {
    let dot = #"{"kind":"dot","points":[[0,0]]}"#
    let valid = #"{"items":[\#(dot)]}"#
    let full = Array(repeating: dot, count: 121).joined(separator: ",")
    let layers = Array(repeating: #"{"label":"x","items":[]}"#, count: 121).joined(separator: ",")
    let cases = [
      (valid + String(repeating: " ", count: 131072), "size_limit"),
      (#"{"items":[]}"#, "item_count"),
      (#"{"items":[\#(full)]}"#, "item_count"),
      (#"{"items":[\#(dot)],"steps":[\#(layers)]}"#, "layer_count"),
      (#"{"xRange":[1,0],"items":[\#(dot)]}"#, "invalid_geometry"),
      (#"{"yRange":[1],"items":[\#(dot)]}"#, "invalid_geometry"),
      (#"{"items":[{"kind":"circle","center":[0,0],"radius":0}]}"#, "invalid_geometry"),
      (#"{"items":[{"kind":"polygon","points":[]}]}"#, "invalid_geometry"),
      (#"{"items":[{"kind":"region","points":[]}]}"#, "invalid_geometry"),
      (#"{"items":[{"kind":"curve","domain":[0,1],"expr":"foo(x)"}]}"#, "invalid_expression"),
      (#"{"items":[\#(dot),{"kind":"curve","domain":[0,1],"expr":"sqrt(-1)"}]}"#, "no_finite_points"),
      (#"{"items":[\#(dot)],"steps":[{"label":"A","items":[]}]}"#, "empty_step"),
      (#"{"items":[{"kind":"not-a-kind"}]}"#, "decoding_error"),
      ("{bad", "decoding_error")
    ]
    for (input, code) in cases {
      let report = LectureInlineDiagram.validateJSON(input)
      #expect(!report.valid && report.errors.contains { $0.code == code && $0.severity == "error" })
      #expect(report.errors.allSatisfy { !$0.message.isEmpty })
    }
    for radius in ["-1", #""bad""#] {
      let raw = #"{"items":[],"steps":[{"label":"A","items":[\#(dot),{"kind":"circle","center":[0,0],"radius":\#(radius)}]}]}"#
      let issue = try #require(LectureInlineDiagram.validateJSON(raw).errors.first)
      #expect(issue.stepIndex == 0 && issue.itemIndex == 1)
      #expect(issue.message.lowercased().contains("radius"))
    }
  }

  @Test func visibilityAndLabelWarnings() throws {
    let report = LectureInlineDiagram.validateJSON(#"""
      {"xRange":[-1,1],"yRange":[-1,1],"items":[
        {"kind":"curve","domain":[-1,1],"expr":"x+4"},
        {"kind":"polynomial","points":[[2,0],[3,0]],"coefficients":[0]},
        {"kind":"piecewise","pieces":[{"domain":[-1,0],"expr":"-3"},{"domain":[0,1],"expr":"x"}]},
        {"kind":"dot","points":[[0,4]]},
        {"kind":"label","points":[[-4,0]],"text":"missing"},
        {"kind":"label","points":[[0,0]],"text":"A"}
      ],"steps":[{"label":"B","items":[
        {"kind":"label","points":[[0,0]],"text":"B"},
        {"kind":"label","points":[[0,1]],"text":"一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十"}
      ]}]}
      """#)
    #expect(report.valid && report.warnings.allSatisfy { $0.severity == "warning" })
    #expect(report.warnings.filter { $0.code == "outside_viewport" }.compactMap(\.itemIndex) == [0,1,2,3,4])
    #expect(report.warnings.contains { $0.code == "label_overlap" && $0.stepIndex == 0 && $0.itemIndex == 0 })
    #expect(report.warnings.contains { $0.code == "label_clipped" && $0.stepIndex == 0 && $0.itemIndex == 1 })
    let empty = LectureInlineDiagram.validateJSON(#"{"xRange":[0,1],"items":[{"kind":"dot","points":[[2,0]]}]}"#)
    #expect(!empty.valid && empty.sketchCount == 0)
    #expect(Set(empty.errors.map(\.code)) == ["invalid_svg", "invalid_sketch"])
  }

  @Test func discontinuityDiagnosticsMatchPaths() throws {
    for expr in ["1/x", "1/(x-0.001)", "1/(x-0.0025)^2", "1/(x-0.006)^2", "sign(x-0.004)", "tan(pi*x/2+1)"] {
      let raw = #"{"items":[{"kind":"curve","domain":[-1,1],"expr":"\#(expr)","samples":101}]}"#
      let report = LectureInlineDiagram.validateJSON(raw)
      #expect(report.valid && report.warnings.contains { $0.code == "discontinuity" }, "\(expr)")
      let diagram = try LectureInlineDiagram(raw)
      #expect(diagram.renderSVG().components(separatedBy: "<polyline ").count == 3, "\(expr)")
      let marks = diagram.sketchElements().marks
      try #require(marks.count == 2)
      #expect(marks[0].geometryBounds.maxX < marks[1].geometryBounds.minX)
    }
    let partial = LectureInlineDiagram.validateJSON(#"{"items":[{"kind":"curve","domain":[-4,1],"expr":"sqrt(x)"}]}"#)
    #expect(partial.valid && partial.warnings.contains { $0.code == "non_finite_samples" })
  }

  @Test func invalidSolutionFencesBecomeLocalizedNotices() {
    for json in ["{private_broken_json", #"{"title":"private_broken_json","items":[]}"#,
                 #"{"title":"private_broken_json","items":[{"kind":"curve","expr":"ln(-1)","domain":[0,1]}]}"#] {
      let markdown = "Before\n```atlas-diagram\n\(json)\n```\nAfter"
      let rendered = LectureMath.extractDiagrams(LectureMath.solutionText(markdown, sections: []))
      #expect(rendered.diagrams.isEmpty)
      #expect(rendered.markdown == "Before\n\n> \(AtlasL10n.Lecture.diagramInvalid)\n\nAfter")
      #expect(!rendered.markdown.contains("private_broken_json"))
    }
  }

  @Test func standaloneCLIAndMCP() throws {
    let f = try Wave1CLITests.Fixture()
    let json = #"{"items":[{"kind":"dot","points":[[0,0]]}]}"#
    let markdown = "---\n\n```atlas-diagram\n\(json)\n```\n```atlas-diagram\n{bad\n```"
    let path = f.root.appendingPathComponent("note.md")
    try markdown.write(to: path, atomically: true, encoding: .utf8)
    let args = ["blackboard", "validate-diagram"]
    let one = try f.call(args + ["--json", json], project: false)
    #expect(one["valid"] == .bool(true) && one["count"] == .number(1))
    #expect(one["error_count"] == .number(0) && one["warning_count"] == .number(0))
    let two = try f.call(args + ["--markdown", path.path])
    #expect(two["valid"] == .bool(false) && two["count"] == .number(2))
    #expect(two["error_count"] == .number(1))
    #expect(try f.call(args + ["--markdown", markdown], project: false) == two)
    try f.call(args + ["--json", json, "--markdown", markdown], error: "INVALID_REQUEST")
    try f.call(args, project: false, error: "INVALID_REQUEST")
    for (params, expected) in [(["json": json], one), (["markdown": path.path, "project_dir": f.project.path], two)] {
      let request: [String: Any] = ["id": 1, "jsonrpc": "2.0", "method": "tools/call",
        "params": ["name": "validate_blackboard_diagram", "arguments": params]]
      let input = String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
      let rpc = try JSONDecoder().decode(AgentValue.self, from: f.run(["mcp"], input: input + "\n"))
      let output = try #require(rpc.fields?["result"]?.fields)
      #expect(output["isError"] == .bool(false))
      #expect(output["structuredContent"]?.fields == expected)
    }
    #expect(!FileManager.default.fileExists(atPath: f.project.path))
  }
}
