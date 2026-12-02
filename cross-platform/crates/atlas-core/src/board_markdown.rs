use crate::{Error, Result, json::Json, mutations::normalize_tags, sha256, widget};
use std::collections::{HashMap, HashSet};

pub(crate) fn single_line(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

pub(crate) struct Node {
    pub key: String,
    pub alternate_key: Option<String>,
    pub parent: Option<usize>,
    pub group: usize,
    pub role: &'static str,
    pub title: String,
    pub body: String,
    pub tags: Vec<Json>,
    pub anchor: Json,
}

pub(crate) fn status(raw: &str) -> Option<(&'static str, &'static str)> {
    Some(match raw.trim() {
        "待定" | "未定稿" | "待确认" => ("待定", "ochre"),
        value if value.eq_ignore_ascii_case("todo") => ("待定", "ochre"),
        "已定稿" | "已确认" => ("已定稿", "sage"),
        "风险" => ("风险", "terracotta"),
        "核心" => ("核心", "slate"),
        "砍项" | "已砍项" => ("砍项", "plum"),
        _ => return None,
    })
}

fn tagged(text: &str) -> (String, Vec<Json>) {
    let mut tags = Vec::new();
    let mut title = String::new();
    let mut rest = text;
    while let Some(c) = rest.chars().next() {
        if c == '`' {
            let len = rest.bytes().take_while(|&byte| byte == b'`').count();
            let marker = &rest[..len];
            if let Some(end) = rest[len..].find(marker) {
                let end = end + 2 * len;
                title.push_str(&rest[..end]);
                rest = &rest[end..];
            } else {
                title.push_str(marker);
                rest = &rest[len..];
            }
            continue;
        }
        let boundary = title
            .chars()
            .next_back()
            .is_none_or(|c| c.is_whitespace() || "，。；：、，,;:(".contains(c));
        let token = match c {
            '[' | '【' => rest[c.len_utf8()..]
                .split_once(if c == '[' { ']' } else { '】' })
                .filter(|(_, tail)| !tail.starts_with(['(', '['])),
            '#' if boundary => {
                let word = rest[1..]
                    .split(|c: char| c.is_whitespace() || "#，。；：、！？，,;:!?()[]".contains(c))
                    .next()
                    .unwrap_or("");
                Some((word, &rest[1 + word.len()..]))
            }
            _ => None,
        };
        if let Some(((name, color), tail)) =
            token.and_then(|(word, tail)| status(word).map(|tag| (tag, tail)))
        {
            tags.push(Json::object([
                ("name", name.into()),
                ("color", color.into()),
            ]));
            rest = tail;
        } else {
            title.push(c);
            rest = &rest[c.len_utf8()..];
        }
    }
    (title.trim().to_owned(), normalize_tags(&tags))
}

pub(crate) fn heading(line: &str) -> Option<(usize, &str)> {
    let trimmed = line.trim_start_matches(' ');
    let level = trimmed.bytes().take_while(|&c| c == b'#').count();
    if line.len() - trimmed.len() > 3
        || !(1..=6).contains(&level)
        || !trimmed[level..].starts_with(char::is_whitespace)
    {
        return None;
    }
    let text = trimmed[level..].trim();
    let stripped = text.trim_end_matches('#');
    Some((
        level,
        if stripped.ends_with(char::is_whitespace) {
            stripped.trim_end()
        } else {
            text
        },
    ))
}

pub(crate) fn bullet(line: &str) -> Option<(usize, &str)> {
    let text = line.trim_start_matches([' ', '\t']);
    let indent = line[..line.len() - text.len()]
        .chars()
        .map(|c| if c == '\t' { 4 } else { 1 })
        .sum();
    let first = text.chars().next()?;
    let offset = if "-+*•◦▪".contains(first) {
        first.len_utf8()
    } else {
        let digits = text.bytes().take_while(u8::is_ascii_digit).count();
        let marker = text[digits..].chars().next()?;
        if digits == 0 || !".)、".contains(marker) {
            return None;
        }
        digits + marker.len_utf8()
    };
    let rest = &text[offset..];
    rest.starts_with(char::is_whitespace)
        .then(|| (indent, rest.trim()))
}

pub(crate) fn fence(line: &str) -> Option<(&str, &str)> {
    let text = line.trim_start_matches(' ');
    let kind = text.as_bytes().first().copied()?;
    if line.len() - text.len() > 3 || !matches!(kind, b'`' | b'~') {
        return None;
    }
    let count = text.bytes().take_while(|&c| c == kind).count();
    (count >= 3).then(|| (&text[..count], text[count..].trim()))
}

pub(crate) fn closes(line: &str, marker: &str) -> bool {
    fence(line).is_some_and(|(other, tail)| tail.is_empty() && other.starts_with(marker))
}

pub(crate) fn backtick_run(text: &str) -> usize {
    text.bytes().take_while(|b| *b == b'`').count()
}

pub(crate) fn code_span(text: &str, opening: usize) -> Option<(&str, &str)> {
    let mut tail = &text[opening..];
    while let Some(at) = tail.find('`') {
        let run = backtick_run(&tail[at..]);
        if run == opening {
            let end = text.len() - tail.len() + at;
            return Some((&text[opening..end], &text[end + run..]));
        }
        tail = &tail[at + run..];
    }
    None
}

pub(crate) fn cells(line: &str) -> Vec<String> {
    let text = line.trim();
    let text = text.strip_prefix('|').unwrap_or(text);
    let mut rest = text
        .strip_suffix('|')
        .filter(|s| !s.ends_with('\\'))
        .unwrap_or(text);
    let mut cells = Vec::new();
    let mut cell = String::new();
    while !rest.is_empty() {
        if rest.starts_with('`') {
            let opening = backtick_run(rest);
            let len = code_span(rest, opening).map_or(opening, |(_, tail)| rest.len() - tail.len());
            cell.push_str(&rest[..len].replace("\\|", "|"));
            rest = &rest[len..];
        } else if let Some(wiki) = rest.strip_prefix("[[")
            && let Some((inside, tail)) = wiki.split_once("]]")
            && !inside.contains(['[', ']'])
        {
            cell.push_str(&rest[..rest.len() - tail.len()].replace("\\|", "|"));
            rest = tail;
        } else if let Some(tail) = rest.strip_prefix("\\|") {
            cell.push('|');
            rest = tail;
        } else if let Some(tail) = rest.strip_prefix('|') {
            cells.push(cell.trim().to_owned());
            cell.clear();
            rest = tail;
        } else {
            let len = rest
                .find(['[', '|', '`', '\\'])
                .unwrap_or(rest.len())
                .max(1);
            cell.push_str(&rest[..len]);
            rest = &rest[len..];
        }
    }
    cells.push(cell.trim().to_owned());
    cells
}

pub(crate) fn table_separator(line: &str) -> bool {
    cells(line).iter().all(|cell| {
        let cell = cell.strip_prefix(':').unwrap_or(cell);
        let cell = cell.strip_suffix(':').unwrap_or(cell);
        cell.len() >= 3 && cell.bytes().all(|b| b == b'-')
    })
}

pub(crate) fn table_rows(body: &str) -> Vec<Vec<String>> {
    body.lines()
        .filter(|line| !line.trim().is_empty())
        .enumerate()
        .filter(|(i, _)| *i != 1)
        .map(|(_, line)| cells(line))
        .collect()
}

pub(crate) fn visual_len(text: &str) -> f64 {
    text.chars()
        .filter(|c| !matches!(c, '*' | '`'))
        .map(|c| if c.is_ascii() { 0.55 } else { 1.0 })
        .sum()
}

pub(crate) fn table_weights(rows: &[Vec<String>], width: f64) -> Vec<f64> {
    let columns = rows.iter().map(Vec::len).max().unwrap_or(1).max(1);
    let mut weights = vec![4.0_f64; columns];
    for (i, row) in rows.iter().enumerate() {
        for (weight, cell) in weights.iter_mut().zip(row) {
            *weight = weight.max(visual_len(cell) * if i == 0 { 1.05 } else { 1.0 });
        }
    }
    for weight in &mut weights {
        *weight = weight.clamp(4.0, 72.0).powf(0.72);
    }
    let total = weights.iter().sum::<f64>();
    let minimum = (width * 0.085).max(68.0).min(width / columns as f64);
    for weight in &mut weights {
        *weight = (width * *weight / total).max(minimum);
    }
    let allocated = weights.iter().sum::<f64>();
    for weight in &mut weights {
        *weight *= width / allocated;
    }
    weights
}

impl Node {
    pub fn size(&self) -> (f64, f64) {
        let (descriptor, display) = widget::extract(&self.body);
        if self.role == "table" {
            let rows = table_rows(&display);
            let width =
                (rows.iter().map(Vec::len).max().unwrap_or(1) as f64 * 118.0 + 24.0).max(460.0);
            let columns = table_weights(&rows, width - 24.0);
            let height = rows
                .iter()
                .map(|row| {
                    row.iter()
                        .zip(&columns)
                        .map(|(cell, width)| {
                            ((visual_len(cell) * 14.0 / (width - 16.0).max(24.0)).ceil() * 20.0
                                + 14.0)
                                .max(28.0)
                        })
                        .fold(28.0, f64::max)
                })
                .sum::<f64>();
            return (width, 86.0 + height);
        }
        let width: f64 = if self.role == "diagram" || descriptor != Json::Null {
            500.0
        } else if self.role == "module" {
            386.0
        } else {
            336.0
        };
        let lines = if display.trim() == self.title {
            0.0
        } else {
            display
                .lines()
                .map(|line| (visual_len(line) * 16.0 / (width - 44.0)).ceil().max(1.0))
                .sum()
        };
        let tags = if self.tags.is_empty() { 0.0 } else { 30.0 };
        let title = (visual_len(&self.title) * 20.0 / (width - 44.0))
            .ceil()
            .max(1.0)
            * 29.0;
        let widget = if descriptor == Json::Null { 0.0 } else { 300.0 };
        (
            width,
            (52.0 + title + tags + 24.0 * lines + widget).max(if self.role == "note" {
                136.0
            } else {
                90.0
            }),
        )
    }
}

fn explicit(text: &str) -> (&str, Option<&str>) {
    if let Some((label, comment)) = text.rsplit_once("<!--")
        && let Some(comment) = comment.trim().strip_suffix("-->")
        && let Some(key) = comment.trim().strip_prefix("atlas:")
    {
        let key = key.trim().strip_prefix("key=").unwrap_or(key.trim()).trim();
        if !key.is_empty()
            && key
                .chars()
                .all(|c| c.is_alphanumeric() || "_.-".contains(c))
        {
            return (label.trim_end(), Some(key));
        }
    }
    (text, None)
}

struct Parser<'a> {
    title: &'a str,
    nodes: Vec<Node>,
    counts: HashMap<String, usize>,
    headings: Vec<(usize, usize)>,
    bullets: Vec<(usize, usize)>,
    group: Option<usize>,
    context: String,
}

impl Parser<'_> {
    fn add(
        &mut self,
        role: &'static str,
        title: &str,
        parent: Option<usize>,
        at: (usize, &str),
        identity: Option<&str>,
    ) -> usize {
        let (raw, key) = explicit(title);
        let (label, mut tags) = tagged(raw);
        if tags.is_empty() {
            for (name, color) in [
                ("核心机制", "slate"),
                ("P0", "terracotta"),
                ("待定", "ochre"),
                ("已定稿", "sage"),
                ("风险", "terracotta"),
            ] {
                if raw.to_ascii_uppercase().contains(name) {
                    tags.push(Json::object([
                        ("name", name.into()),
                        ("color", color.into()),
                    ]));
                }
            }
            tags = normalize_tags(&tags);
        }
        let label: String = if label.is_empty() { raw } else { &label }
            .chars()
            .take(160)
            .collect();
        let parent_key = parent.map_or("", |i| self.nodes[i].key.as_str());
        let seed = format!(
            "{parent_key}\u{1f}{role}\u{1f}{}",
            identity.unwrap_or(&label)
        );
        let serial = self.counts.entry(seed.clone()).or_default();
        let alternate_key =
            if key.is_none() && (role == "note" || (role == "outline" && bullet(at.1).is_some())) {
                let alternate = if role == "note" { "outline" } else { "note" };
                let seed = format!("{parent_key}\u{1f}{alternate}\u{1f}{label}");
                Some(format!(
                    "{alternate}/{}/{}",
                    &sha256::hex(seed.as_bytes())[..24],
                    serial
                ))
            } else {
                None
            };
        let key = key.map_or_else(
            || format!("{role}/{}/{}", &sha256::hex(seed.as_bytes())[..24], serial),
            |k| format!("id/{k}"),
        );
        *serial += 1;
        let index = self.nodes.len();
        self.nodes.push(Node {
            key,
            alternate_key,
            parent,
            group: if role == "module" {
                index
            } else {
                self.group.unwrap()
            },
            role,
            title: label,
            body: String::new(),
            tags,
            anchor: Json::object([
                (
                    "heading",
                    self.context.chars().take(400).collect::<String>().into(),
                ),
                ("line", at.0.into()),
                (
                    "quote",
                    at.1.trim().chars().take(240).collect::<String>().into(),
                ),
            ]),
        });
        index
    }

    fn root(&mut self, at: (usize, &str)) -> usize {
        if let Some(group) = self.group {
            return group;
        }
        self.context = self.title.to_owned();
        let group = self.add("module", self.title, None, at, Some("intro"));
        self.group = Some(group);
        group
    }

    fn current(&self) -> usize {
        self.bullets
            .last()
            .or(self.headings.last())
            .map(|p| p.1)
            .or(self.group)
            .unwrap()
    }

    fn append_text(&mut self, index: usize, body: &str, gap: bool) {
        let (display, tags) = tagged(body);
        if tags.is_empty() {
            self.append(index, body, gap);
        } else {
            let node = &mut self.nodes[index];
            node.tags.extend(tags);
            node.tags = normalize_tags(&node.tags);
            if !display.is_empty() {
                self.append(index, &display, gap);
            }
        }
    }

    fn append(&mut self, index: usize, body: &str, gap: bool) {
        let out = &mut self.nodes[index].body;
        if !out.is_empty() {
            out.push_str(if gap { "\n\n" } else { "\n" });
        }
        out.push_str(body);
    }
}

pub(crate) fn parse(source: &str, title: &str) -> Result<Vec<Node>> {
    let lines: Vec<_> = source.lines().collect();
    let has_sections = lines
        .iter()
        .scan(None, |open, line| {
            if let Some(marker) = *open {
                if closes(line, marker) {
                    *open = None;
                }
                return Some(false);
            }
            if let Some((marker, _)) = fence(line) {
                *open = Some(marker);
                return Some(false);
            }
            Some(heading(line).is_some_and(|(level, _)| level == 2))
        })
        .any(|is_section| is_section);
    let mut p = Parser {
        title,
        nodes: vec![],
        counts: HashMap::new(),
        headings: vec![],
        bullets: vec![],
        group: None,
        context: String::new(),
    };
    let mut i = 0;
    let mut gap = false;
    while i < lines.len() {
        let at = (i, lines[i]);
        let line = at.1.trim();
        i += 1;
        if line.is_empty() {
            gap = true;
            continue;
        }
        if let Some((level, label)) = heading(at.1) {
            p.bullets.clear();
            if level == 1 && has_sections {
                p.context = label.to_owned();
                if p.group.is_none() {
                    p.title = explicit(label).0;
                }
                continue;
            }
            if level <= 2 {
                p.context = label.to_owned();
                p.headings.clear();
                p.group = Some(p.add("module", label, None, at, None));
            } else {
                let root = p.root(at);
                p.context = label.to_owned();
                p.headings.retain(|&(existing, _)| existing < level);
                let parent = p.headings.last().map_or(root, |p| p.1);
                let card = p.add("outline", label, Some(parent), at, None);
                p.headings.push((level, card));
            }
            gap = false;
            continue;
        }
        p.root(at);
        if let Some((marker, info)) = fence(at.1) {
            let language = info.split_whitespace().next().unwrap_or("");
            while i < lines.len() {
                i += 1;
                if closes(lines[i - 1], marker) {
                    break;
                }
            }
            let body = lines[at.0..i].join("\n");
            let owner = p.current();
            if language == "atlas-widget" && widget::extract(&body).0 != Json::Null {
                p.append(owner, &body, true);
            } else {
                let (role, label, identity) = if language.eq_ignore_ascii_case("mermaid") {
                    ("diagram", "流程图", "diagram")
                } else {
                    (
                        "outline",
                        if language.is_empty() {
                            "代码"
                        } else {
                            language
                        },
                        "code",
                    )
                };
                let card = p.add(role, label, Some(owner), at, Some(identity));
                p.append(card, &body, false);
            }
        } else if i < lines.len() && line.contains('|') && table_separator(lines[i]) {
            i += 1;
            while i < lines.len()
                && lines[i].contains('|')
                && fence(lines[i]).is_none()
                && heading(lines[i]).is_none()
            {
                i += 1;
            }
            let previous = lines[..at.0]
                .iter()
                .rev()
                .find(|line| !line.trim().is_empty())
                .map(|line| line.trim());
            let caption = previous.and_then(|line| {
                if let Some((_, title)) = heading(line) {
                    return Some(explicit(title).0.to_owned());
                }
                let (bold, key) = explicit(line);
                let label = bold.strip_prefix("**")?.strip_suffix("**")?;
                Some(key.map_or_else(
                    || label.to_owned(),
                    |key| format!("{label} <!-- atlas:{key} -->"),
                ))
            });
            let fallback = cells(line)
                .into_iter()
                .next()
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| "数值表".into());
            // A caption may itself carry an explicit key.
            let card = p.add(
                "table",
                caption.as_deref().unwrap_or(&fallback),
                Some(p.current()),
                at,
                Some("table"),
            );
            p.append(card, &lines[at.0..i].join("\n"), false);
        } else if explicit(line).0.starts_with("**")
            && explicit(line).0.ends_with("**")
            && lines[i..]
                .iter()
                .position(|line| !line.trim().is_empty())
                .is_some_and(|next| {
                    let next = i + next;
                    next + 1 < lines.len()
                        && lines[next].contains('|')
                        && table_separator(lines[next + 1])
                })
        {
            // The table branch consumes the caption.
        } else if let Some((indent, text)) = bullet(at.1).or_else(|| {
            let (_, tags) = tagged(line);
            (line.starts_with(['[', '【']) && !tags.is_empty()).then_some((0, line))
        }) {
            p.bullets.retain(|&(existing, _)| existing < indent);
            let (raw, key) = explicit(text);
            let colon = raw
                .find([':', '：'])
                .filter(|&at| raw[..at].chars().count() <= 60);
            let (title, body) = colon.map_or((raw, raw), |at| {
                (&raw[..at], raw[at..].trim_start_matches([':', '：']).trim())
            });
            let (_, tags) = tagged(title);
            let role = if tags.iter().any(|tag| tag["name"].text() == "待定") {
                "note"
            } else {
                "outline"
            };
            let label = key.map_or_else(
                || title.to_owned(),
                |key| format!("{title} <!-- atlas:{key} -->"),
            );
            let card = p.add(role, &label, Some(p.current()), at, None);
            let body = if colon.is_none() {
                tagged(body).0
            } else {
                body.to_owned()
            };
            p.append_text(card, &body, false);
            p.bullets.push((indent, card));
        } else {
            p.append_text(p.current(), at.1, gap);
        }
        gap = false;
    }
    let mut keys = HashSet::new();
    if p.nodes.iter().any(|n| !keys.insert(&n.key)) {
        return Err(Error::Invalid("Duplicate Markdown board key".into()));
    }
    Ok(p.nodes)
}
