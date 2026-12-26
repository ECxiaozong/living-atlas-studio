import AtlasIPC
import Foundation

public enum BoardTemplateCatalog {
  enum Kind: String, Sendable {
    case systemDesign = "system-design"
    case productSpec = "product-spec"
    case meetingReview = "meeting-review"
    case researchSynthesis = "research-synthesis"
    case lectureCourse = "lecture-course"
    case creativePrototype = "creative-prototype"
  }

  public struct Template: Identifiable, Sendable {
    let kind: Kind
    public let icon: String
    public var id: String { kind.rawValue }
    public var title: String { title(language: nil) }
    public var summary: String { summary(language: nil) }
    public var regionCount: Int { regionTitles().count }

    public func title(language: String?) -> String {
      CoreL10n.BoardTemplates.title(kind, language: language)
    }

    public func summary(language: String?) -> String {
      CoreL10n.BoardTemplates.summary(kind, language: language)
    }

    public func markdown(language: String? = nil) -> String {
      CoreL10n.BoardTemplates.markdown(kind, language: language)
    }

    public func regionTitles(language: String? = nil) -> [String] {
      BoardDocumentParser.topLevelTitles(in: markdown(language: language))
    }
  }

  public static let templates: [Template] = [
    .init(kind: .systemDesign, icon: "point.3.connected.trianglepath.dotted"),
    .init(kind: .productSpec, icon: "list.bullet.rectangle"),
    .init(kind: .meetingReview, icon: "checkmark.bubble"),
    .init(kind: .researchSynthesis, icon: "tablecells"),
    .init(kind: .creativePrototype, icon: "arrow.triangle.2.circlepath"),
    .init(kind: .lectureCourse, icon: "person.and.background.dotted"),
  ]

  public static func template(id: String) -> Template? { templates.first { $0.id == id } }

  package static var listing: AgentValue {
    .object(["templates": .list(templates.map { template in
      .object(["id": .string(template.id), "title": .string(template.title), "summary": .string(template.summary),
               "region_count": .number(Double(template.regionCount))])
    })])
  }

  package static func require(id: String?) throws -> Template {
    let available = templates.map(\.id).joined(separator: ", ")
    guard let id, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw AgentFault("MISSING_TEMPLATE", CoreL10n.BoardTemplates.missing(available))
    }
    guard let template = template(id: id) else {
      throw AgentFault("UNKNOWN_TEMPLATE", CoreL10n.BoardTemplates.unknown(id, available))
    }
    return template
  }

  package static func validateInput(_ params: [String: AgentValue]) throws {
    if params["template"] != nil {
      guard params["markdown"] == nil, params["structure"] == nil, params["images"] == nil else {
        throw AgentFault("BOARD_INPUT_CONFLICT", CoreL10n.BoardTemplates.conflict)
      }
      _ = try require(id: params["template"]?.text)
    } else if params["markdown"] == nil && params["structure"] == nil {
      throw AgentFault("MISSING_BOARD_INPUT", CoreL10n.BoardTemplates.missingInput(templates.map(\.id).joined(separator: ", ")))
    }
  }
}
