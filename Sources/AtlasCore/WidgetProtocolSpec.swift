import AtlasIPC
import Foundation

/// The public wire contract reported by `atlas widget spec`.
public enum WidgetProtocolSpec {
  public static let version = "atlas-widget-v1"
  static let manifestVersions = 1...2

  public enum HostMessage: String {
    case initialize = "init"
    case contextChanged, saved, markResolved, markCreated, focusTarget
  }

  public enum WidgetMessage: String {
    case ready, save, resolveMark, createMark, focusTarget, roomChanged, notify
  }

  public static func json() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(document)
  }

  public static var document: AgentValue {
    let anchorExample: AgentValue = .object(["room": .string("room_02"), "x": .string("120"), "y": .string("64")])
    let coordinateInput: AgentValue = .object(["room": .string("room_02"), "x": .number(120), "y": .number(64)])
    let params: AgentValue = .object(["room": .string("room_02"), "mode": .string("play")])
    let kind = field("string", .string("risk"), values: BoardReviewMark.Kind.allCases.map(\.rawValue))
    let markText = field("string", .string("Check this position"))
    let markFields = [
      "id": field("string", .string("mark-id")),
      "kind": kind,
      "text": markText,
      "resolved": field("boolean", .bool(false)),
      "anchor": field("object<string, string>", anchorExample, required: false),
    ]
    let mark = object(markFields)
    let ok = field("boolean", .bool(true))
    let error = field("string", .string("Could not complete the request"), required: false)
    let markID = field("string", .string("mark-id"))
    let thumbnail = field("string", .string("data:image/png;base64,…"), required: false,
      description: "A base64 PNG or JPEG data URL.")
    let thumbnails = field("object<string, string>", .object(["room_02": thumbnail.example]), required: false)
    let theme = object([
      "appearance": field("string", .string("light"), values: ["light", "dark"]),
      "canvasBg": field("string", .string("#F7F3E8")),
      "surfaceBg": field("string", .string("#FAF6ED")),
      "ink": field("string", .string("#252C31")),
      "accent": field("string", .string("#2A4C5D")),
      "brass": field("string", .string("#B5966A")),
      "fontFamily": field("string", .string("system-ui, sans-serif")),
    ])
    let launch = HostMessage.initialize.rawValue
    let host = [
      launch: message(launch, [
        "pluginId": field("string", .string("example-widget")),
        "cardId": field("string", .string("card-id"), description: "Empty for a workspace without a card binding."),
        "params": field("object<string, string>", params),
        "theme": field("string", .string("light"), values: ["light"]),
        "presentation": field("string", .string("inline"), values: ["inline", "sheet", "workspace"]),
        "hostTheme": theme,
        "file": object([
          "path": field("string", .string("/path/to/workspace/scene.json")),
          "content": field("string", .string("{}"), required: false),
        ], required: false, description: "Included when the card binds a file and the manifest allows file access."),
        "marks": field("array", .list([mark.example]), items: mark.schema),
      ]),
      HostMessage.contextChanged.rawValue: message(HostMessage.contextChanged.rawValue, [
        "cardId": field("string", .string("card-id")), "params": field("object<string, string>", params),
        "marks": field("array", .list([mark.example]), items: mark.schema), "hostTheme": theme,
      ]),
      HostMessage.saved.rawValue: message(HostMessage.saved.rawValue, ["ok": ok, "message": error]),
      HostMessage.markResolved.rawValue: message(HostMessage.markResolved.rawValue, ["ok": ok, "markId": markID, "message": error]),
      HostMessage.markCreated.rawValue: message(HostMessage.markCreated.rawValue, [
        "ok": ok, "mark": object(markFields, required: false, description: "Included on success.",
          includeInExample: true), "message": error,
      ]),
      HostMessage.focusTarget.rawValue: message(HostMessage.focusTarget.rawValue, [
        "match": field("object<string, string>", anchorExample),
      ]),
    ]
    let widget = [
      WidgetMessage.ready.rawValue: message(WidgetMessage.ready.rawValue),
      WidgetMessage.save.rawValue: message(WidgetMessage.save.rawValue, [
        "content": field("string | object | array", .object([:]), required: false,
          description: "Written to the bound file when file access is enabled."),
        "thumbnailDataUrl": thumbnail,
        "thumbnailsByKey": thumbnails,
        "thumbnailsByRoom": thumbnails,
        "params": field("object<string, string>", params, required: false),
      ]),
      WidgetMessage.resolveMark.rawValue: message(WidgetMessage.resolveMark.rawValue, [
        "markId": markID, "resolution": field("string", .string("Checked"), required: false),
      ]),
      WidgetMessage.createMark.rawValue: message(WidgetMessage.createMark.rawValue, [
        "kind": kind, "text": markText,
        "anchor": field("object<string, string | number>", coordinateInput,
          description: "Nonempty plugin-defined target. Finite numbers are returned as strings."),
      ]),
      WidgetMessage.focusTarget.rawValue: message(WidgetMessage.focusTarget.rawValue, [
        "match": field("object<string, string>", .object(["key": .string("room_02")]),
          description: "Find a card that shares the bound file and matches these parameters."),
      ]),
      WidgetMessage.roomChanged.rawValue: message(WidgetMessage.roomChanged.rawValue, ["room": field("string", .string("room_02"))]),
      WidgetMessage.notify.rawValue: message(WidgetMessage.notify.rawValue, ["message": field("string", .string("Ready to play"))]),
    ]
    let manifest = object([
      "schemaVersion": field("integer", .number(2), required: false,
        description: "Supported versions: \(manifestVersions.lowerBound)–\(manifestVersions.upperBound). Defaults to 1."),
      "id": field("string", .string("example-widget")),
      "name": field("string", .string("Example widget")),
      "version": field("string", .string("1.0.0"), required: false),
      "description": field("string", .string("Preview a scene"), required: false),
      "icon": field("string", .string("puzzlepiece.extension"), required: false),
      "keywords": field("string", .string("preview"), required: false),
      "command": field("string", .string("run.sh"), required: false, description: "Path relative to the plugin root."),
      "args": field("array", .list([.string("--preview")]), required: false, items: .object(["type": .string("string")])),
      "timeoutSeconds": field("integer", .number(15), required: false),
      "widget": object([
        "entry": field("string", .string("index.html"), description: "HTML file relative to the plugin root."),
        "actionLabel": field("string", .string("Open preview"), required: false),
        "devUrl": field("string", .string("http://localhost:5173"), required: false, description: "HTTP loopback development URL."),
        "allowFileBridge": field("boolean", .bool(true), required: false),
        "defaultWidth": field("integer", .number(1040), required: false),
        "defaultHeight": field("integer", .number(720), required: false),
        "sidebar": object([
          "supported": field("boolean", .bool(true), description: "Offer a full-window sidebar workbench."),
          "label": field("string", .string("Studio"), required: false, description: "Defaults to the manifest name."),
          "icon": field("string", .string("square.grid.2x2"), required: false, description: "SF Symbol. Defaults to the plugin icon."),
          "defaultMode": field("string", .string("edit"), required: false, description: "Default workspace mode when params omit mode. Defaults to edit.", values: ["play", "edit"]),
          "keepAlive": field("boolean", .bool(true), required: false, description: "Retain the mounted workbench while hidden. Defaults to true."),
        ], required: false, includeInExample: true),
        "inline": object([
          "supported": field("boolean", .bool(true)),
          "actionLabel": field("string", .string("Play"), required: false),
          "minWidth": field("integer", .number(360), required: false, description: "Positive CSS width in pixels."),
          "minHeight": field("integer", .number(240), required: false, description: "Positive CSS height in pixels."),
        ], required: false, includeInExample: true),
      ], required: false, includeInExample: true),
    ], description: "manifest.json requires at least one of widget or command.")
    let card = object([
      "plugin": field("string", .string("example-widget")),
      "title": field("string", .string("Preview"), required: false),
      "action": field("string", .string("Open preview"), required: false),
      "file": field("string", .string("scene.json"), required: false),
      "dev_url": field("string", .string("http://localhost:5173"), required: false),
    ], description: "One key: value pair per line. Other keys are passed to the widget as string params.")
    var cardSyntax = card.schema.fields ?? [:]
    cardSyntax["fence"] = .string("atlas-widget")
    cardSyntax["example"] = .string("```atlas-widget\nplugin: example-widget\nfile: scene.json\nroom: room_02\n```")
    return .object([
      "openWorkspace": .string("atlas widget open --plugin <id> --presentation workspace"),
      "protocol": .string(version), "manifestSchema": manifest.schema, "cardSyntax": .object(cardSyntax),
      "hostToWidget": .object(host), "widgetToHost": .object(widget),
    ])
  }

  private struct Field {
    let schema: AgentValue
    let example: AgentValue
    let includeInExample: Bool
  }

  private static func field(_ type: String, _ example: AgentValue, required: Bool = true,
                            description: String? = nil, values: [String]? = nil, items: AgentValue? = nil) -> Field {
    var schema: [String: AgentValue] = ["type": .string(type), "required": .bool(required), "example": example]
    if let description { schema["description"] = .string(description) }
    if let values { schema["enum"] = .list(values.map(AgentValue.string)) }
    if let items { schema["items"] = items }
    return Field(schema: .object(schema), example: example, includeInExample: required)
  }

  private static func object(_ fields: [String: Field], required: Bool = true, description: String? = nil,
                             includeInExample: Bool = false) -> Field {
    let example = AgentValue.object(fields.filter { $0.value.includeInExample }.mapValues(\.example))
    var schema: [String: AgentValue] = ["type": .string("object"), "required": .bool(required),
      "fields": .object(fields.mapValues(\.schema)), "example": example]
    if let description { schema["description"] = .string(description) }
    return Field(schema: .object(schema), example: example, includeInExample: required || includeInExample)
  }

  private static func message(_ type: String, _ fields: [String: Field] = [:]) -> AgentValue {
    object(fields.merging(["protocol": field("string", .string(version)), "type": field("string", .string(type))]) { _, key in key }).schema
  }
}
