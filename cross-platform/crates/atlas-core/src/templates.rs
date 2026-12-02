use crate::{Error, Result, json::Json, store::Store};

struct Template {
    id: &'static str,
    zh: (&'static str, &'static str, &'static str),
    en: (&'static str, &'static str, &'static str),
}

macro_rules! template {
    ($id:literal, $zh:literal, $zh_hint:literal, $en:literal, $en_hint:literal) => {
        Template {
            id: $id,
            zh: (
                $zh,
                $zh_hint,
                include_str!(concat!("templates/", $id, ".zh.md")),
            ),
            en: (
                $en,
                $en_hint,
                include_str!(concat!("templates/", $id, ".en.md")),
            ),
        }
    };
}

const TEMPLATES: [Template; 5] = [
    template!(
        "system-design",
        "系统设计",
        "需求、边界与架构取舍",
        "System Design",
        "Requirements, boundaries, and architecture trade-offs"
    ),
    template!(
        "product-spec",
        "产品规格",
        "场景、范围与验收标准",
        "Product Spec",
        "Use cases, scope, and acceptance criteria"
    ),
    template!(
        "meeting-review",
        "会议评审",
        "决策、争议与后续行动",
        "Meeting Review",
        "Decisions, open issues, and follow-up"
    ),
    template!(
        "research-synthesis",
        "研究综述",
        "证据、解释与研究缺口",
        "Research Synthesis",
        "Evidence, interpretations, and gaps"
    ),
    template!(
        "creative-prototype",
        "创意原型",
        "创意假设、试作与测试",
        "Creative Prototype",
        "Concept hypotheses, prototypes, and tests"
    ),
];

pub fn list_board_templates() -> Json {
    let localized = |zh: &str, en: &str| Json::object([("zh", zh.into()), ("en", en.into())]);
    Json::object([(
        "templates",
        TEMPLATES
            .iter()
            .map(|entry| {
                Json::object([
                    ("id", entry.id.into()),
                    ("title", localized(entry.zh.0, entry.en.0)),
                    ("description", localized(entry.zh.1, entry.en.1)),
                ])
            })
            .collect::<Vec<_>>()
            .into(),
    )])
}

pub fn template_markdown(id: &str, lang: &str, title: &str) -> Result<String> {
    let entry = TEMPLATES
        .iter()
        .find(|entry| entry.id == id)
        .ok_or_else(|| Error::Missing(format!("Unknown board template: {id}")))?;
    let body = match lang {
        "zh" => entry.zh.2,
        "en" => entry.en.2,
        _ => return Err(Error::Invalid("Template language must be zh or en".into())),
    };
    let heading = title.split_whitespace().collect::<Vec<_>>().join(" ");
    Ok(format!("# {heading}\n\n{body}"))
}

impl Store {
    pub fn create_board_from_template(
        &self,
        title: &str,
        id: &str,
        lang: &str,
        apply: bool,
    ) -> Result<Json> {
        self.create_markdown_board(title, &template_markdown(id, lang, title)?, apply, true)
    }
}
