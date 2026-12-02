//! Schema-v1 board imports use the native placement metadata and canvas journal.
use crate::{
    Error, Result,
    board_history::{Journal, Table},
    board_markdown::{self, Node},
    json::Json,
    mutations::{normalize_tags, put_setting, stamp, uuid},
    sha256,
    sqlite::Connection,
    store::{self, Store},
};
use std::collections::{HashMap, HashSet};

const PADDING: f64 = 36.0;
const CARD_GAP: f64 = 28.0;
const GROUP_GAP: f64 = 68.0;

#[derive(Clone, Copy, Default, PartialEq)]
struct Frame {
    x: f64,
    y: f64,
    w: f64,
    h: f64,
}

impl Frame {
    fn read(row: &Json) -> Self {
        Self {
            x: row["x"].f64().unwrap_or_default(),
            y: row["y"].f64().unwrap_or_default(),
            w: row["width"].f64().unwrap_or_default(),
            h: row["height"].f64().unwrap_or_default(),
        }
    }
    fn right(self) -> f64 {
        self.x + self.w
    }
    fn bottom(self) -> f64 {
        self.y + self.h
    }
    fn intersects(self, other: Self, gap: f64) -> bool {
        self.x < other.right() + gap
            && other.x < self.right() + gap
            && self.y < other.bottom() + gap
            && other.y < self.bottom() + gap
    }
    fn below(mut self, obstacles: &[Self], gap: f64) -> Self {
        while let Some(bottom) = obstacles
            .iter()
            .filter(|r| self.intersects(**r, gap))
            .map(|r| r.bottom())
            .reduce(f64::max)
        {
            self.y = bottom + gap;
        }
        self
    }
    fn include(&mut self, other: Self) {
        let (x, y) = (self.x.min(other.x - PADDING), self.y.min(other.y - PADDING));
        self.w = self.right().max(other.right() + PADDING) - x;
        self.h = self.bottom().max(other.bottom() + PADDING) - y;
        self.x = x;
        self.y = y;
    }
    fn add_to(self, row: &mut Json) -> Result<()> {
        for (key, value) in [
            ("x", self.x),
            ("y", self.y),
            ("width", self.w),
            ("height", self.h),
        ] {
            row.set(key, value)?;
        }
        Ok(())
    }
}

struct Existing {
    row: Json,
    state: Json,
}
impl Existing {
    fn id(&self) -> &str {
        self.row["id"].text()
    }
    fn key(&self) -> &str {
        self.state["source_key"].text()
    }
    fn region(&self) -> &str {
        self.row["parent_region_id"].text()
    }
    fn protected(&self) -> bool {
        self.state["pinned_by_user"].as_bool() == Some(true)
            || self.state["protected"].as_bool() == Some(true)
            || self.row["draft_id"] != Json::Null
    }
    fn empty_heading(&self) -> bool {
        self.state["role"].text() == "outline"
            && self.state["anchor"]["quote"].text().starts_with('#')
            && self.row["body"].text().is_empty()
            && self.row["draft_id"] == Json::Null
    }
}

struct Group {
    key: String,
    id: String,
    topic: Json,
    frame: Frame,
    original: Option<Frame>,
    fixed: bool,
    reserved: Vec<Frame>,
}
struct Card<'a> {
    node: &'a Node,
    group: usize,
    id: String,
    content: String,
    old: Option<&'a Existing>,
    frame: Frame,
}

impl Store {
    pub fn create_board(&self, title: &str, markdown: &str, apply: bool) -> Result<Json> {
        self.create_markdown_board(title, markdown, apply, false)
    }

    pub(crate) fn create_markdown_board(
        &self,
        title: &str,
        markdown: &str,
        apply: bool,
        new_canvas: bool,
    ) -> Result<Json> {
        let title = title.trim();
        if title.is_empty() || title.chars().count() > 240 {
            return Err(Error::Invalid(
                "Board title must contain 1–240 characters".into(),
            ));
        }
        let nodes = board_markdown::parse(markdown, title)?;
        if nodes.is_empty() {
            return Err(Error::Invalid("Markdown has no board content".into()));
        }
        self.connect()?.transaction(apply, |db| {
            let active = store::scene_canvas(db)?;
            let fresh = new_canvas || active.is_empty() || db.one("SELECT 1 FROM placement WHERE view_id=? UNION ALL SELECT 1 FROM region WHERE view_id=? LIMIT 1",
                &[active.as_str().into(), active.as_str().into()])?.is_some();
            let canvas = if fresh { uuid(db)? } else { active };
            update(db, &uuid(db)?, &canvas, title, &nodes, markdown, Options { create: true, apply, prune: false })
        })
    }

    pub fn sync_board(
        &self,
        board: &str,
        markdown: &str,
        prune: bool,
        apply: bool,
    ) -> Result<Json> {
        self.connect()?.transaction(apply, |db| {
            let canvas_key = format!("board.canvas.{board}");
            let mut canvas = store::setting(db, &canvas_key)?.text().to_owned();
            if canvas.is_empty() {
                let rows = db.query("SELECT DISTINCT p.view_id FROM placement p JOIN content_node n ON n.id=p.content_id
                    WHERE json_extract(p.reader_state_json,'$.board_id')=? AND n.deleted_at IS NULL", &[board.into()])?;
                if rows.len() != 1 { return Err(Error::Missing("Board ID must identify one board".into())); }
                canvas = rows[0]["view_id"].text().to_owned();
            }
            store::require_canvas(db, &canvas)?;
            let saved = store::setting(db, &format!("board.title.{board}"))?;
            let row = db.one("SELECT title FROM canvas_view WHERE id=?", &[canvas.as_str().into()])?.unwrap_or_default();
            let title = saved.as_str().unwrap_or(row["title"].text());
            let nodes = board_markdown::parse(markdown, title)?;
            update(db, board, &canvas, title, &nodes, markdown, Options { create: false, apply, prune })
        })
    }
}

struct Options {
    create: bool,
    apply: bool,
    prune: bool,
}

fn update(
    db: &Connection,
    board: &str,
    canvas: &str,
    title: &str,
    nodes: &[Node],
    markdown: &str,
    options: Options,
) -> Result<Json> {
    let existing = db.query("SELECT p.*,n.title,n.current_version_id,v.body_markdown AS body,d.id AS draft_id
        FROM placement p JOIN content_node n ON n.id=p.content_id JOIN content_version v ON v.id=n.current_version_id
        LEFT JOIN draft d ON d.content_id=n.id WHERE p.view_id=? AND n.deleted_at IS NULL
        AND json_extract(p.reader_state_json,'$.board_id')=? AND json_type(p.reader_state_json,'$.source_key')='text' ORDER BY p.rowid",
        &[canvas.into(), board.into()])?.into_iter().map(|row| Ok(Existing { state: Json::parse(row["reader_state_json"].text())?, row }))
        .collect::<Result<Vec<_>>>()?;
    let old: HashMap<_, _> = existing.iter().map(|e| (e.key(), e)).collect();
    if old.len() != existing.len() {
        return Err(Error::Conflict(
            "Board contains duplicate source keys".into(),
        ));
    }
    let all_placements = store::raw_cards(db, "view_id", canvas)?;
    let all_regions = db.query(
        "SELECT * FROM region WHERE view_id=? ORDER BY rowid",
        &[canvas.into()],
    )?;
    let marks = store::stored_marks(db)?;
    let mut previous: Vec<_> = nodes
        .iter()
        .map(|node| old.get(node.key.as_str()).copied())
        .collect();
    let mut matched: HashSet<_> = previous.iter().flatten().map(|item| item.id()).collect();
    for (prior, node) in previous.iter_mut().zip(nodes) {
        if prior.is_none()
            && let Some(item) = node
                .alternate_key
                .as_deref()
                .and_then(|key| old.get(key))
                .copied()
            && matched.insert(item.id())
        {
            *prior = Some(item);
        }
    }
    let (removed, removed_regions) = removals(
        db,
        &existing,
        nodes,
        &previous,
        canvas,
        options.prune,
        &marks,
    )?;
    let mut cards = Vec::new();
    let mut groups = HashMap::new();
    for (index, node) in nodes.iter().enumerate() {
        let prior = previous[index];
        let id = prior
            .map(|e| Ok(e.id().to_owned()))
            .unwrap_or_else(|| uuid(db))?;
        let content = prior
            .map(|e| Ok(e.row["content_id"].text().to_owned()))
            .unwrap_or_else(|| uuid(db))?;
        if let Some(old) = prior.filter(|old| old.protected())
            && (node.role == "module") != (old.state["role"].text() == "module")
        {
            return Err(Error::Conflict(format!(
                "Protected section/card {} changed heading level",
                node.key
            )));
        }
        if node.role == "module" {
            let saved = prior
                .filter(|e| e.state["role"].text() == "module")
                .and_then(|e| all_regions.iter().find(|r| r["id"].text() == e.region()));
            groups.insert(
                index,
                match saved {
                    Some(row) => Group {
                        key: node.key.clone(),
                        id: row["id"].text().to_owned(),
                        topic: row["topic_id"].clone(),
                        frame: Frame::read(row),
                        original: Some(Frame::read(row)),
                        fixed: false,
                        reserved: vec![],
                    },
                    None => Group {
                        key: node.key.clone(),
                        id: uuid(db)?,
                        topic: uuid(db)?.into(),
                        frame: Frame::default(),
                        original: None,
                        fixed: false,
                        reserved: vec![],
                    },
                },
            );
        }
        cards.push(Card {
            node,
            group: node.group,
            id,
            content,
            old: prior,
            frame: Frame::default(),
        });
    }
    // A source move can keep its hand-edited card in the original section. New
    // descendants follow the actual parent so the native outline stays consistent.
    let mut group_by_region: HashMap<_, _> =
        groups.iter().map(|(&i, g)| (g.id.clone(), i)).collect();
    for i in 0..cards.len() {
        if let Some(old) = cards[i].old.filter(|e| e.protected()) {
            let region = old.region();
            let effective = if let Some(&index) = group_by_region.get(region) {
                index
            } else {
                let row = all_regions
                    .iter()
                    .find(|r| r["id"].text() == region)
                    .ok_or_else(|| {
                        Error::Conflict(format!("Protected card {} has no section", old.id()))
                    })?;
                let index = nodes.len() + group_by_region.len();
                group_by_region.insert(region.to_owned(), index);
                groups.insert(
                    index,
                    Group {
                        key: old.state["board_module"].text().to_owned(),
                        id: region.to_owned(),
                        topic: row["topic_id"].clone(),
                        frame: Frame::read(row),
                        original: Some(Frame::read(row)),
                        fixed: true,
                        reserved: vec![],
                    },
                );
                index
            };
            cards[i].group = effective;
        } else if let Some(parent) = cards[i].node.parent {
            cards[i].group = cards[parent].group;
        }
    }
    layout(
        db,
        &mut cards,
        &mut groups,
        &all_placements,
        &all_regions,
        &removed,
        &removed_regions,
    )?;
    let changes = cards
        .iter()
        .filter_map(|card| match card.old {
            None => Some(("added", card.node.key.as_str())),
            Some(old) if old.protected() => Some(("protected", card.node.key.as_str())),
            Some(old)
                if old.row["body"].text() != card.node.body
                    || old.row["title"].text() != card.node.title
                    || old.state["tags"].array() != card.node.tags
                    || old.state["role"].text() != card.node.role
                    || old.region() != groups[&card.group].id
                    || old.state["board_parent"].as_str()
                        != card.node.parent.map(|parent| cards[parent].id.as_str())
                    || Frame::read(&old.row) != card.frame =>
            {
                Some(("updated", card.node.key.as_str()))
            }
            _ => None,
        })
        .chain(
            existing
                .iter()
                .filter(|e| !matched.contains(e.id()))
                .map(|e| {
                    (
                        if removed.contains(e.id()) {
                            "removed"
                        } else {
                            "retained"
                        },
                        e.key(),
                    )
                }),
        )
        .map(|(kind, key)| Json::object([("kind", kind.into()), ("key", key.into())]))
        .collect::<Vec<_>>();
    let mut batch = None;
    if options.apply {
        let now = stamp(db)?;
        let mut journal = Journal::default();
        if options.create {
            journal.upsert(
                db,
                Table::Canvas,
                canvas,
                Json::object([("id", canvas.into()), ("title", title.into())]),
            )?;
            journal.setting(db, "view.activeCanvas", canvas.into(), &now)?;
        }
        journal.setting(db, &format!("board.title.{board}"), title.into(), &now)?;
        journal.setting(db, &format!("board.canvas.{board}"), canvas.into(), &now)?;
        journal.setting(
            db,
            &format!("board.order.{board}"),
            nodes
                .iter()
                .filter(|n| n.role == "module")
                .map(|n| n.key.as_str().into())
                .collect::<Vec<Json>>()
                .into(),
            &now,
        )?;
        let source = source(db, &mut journal, board, title, markdown, &now)?;
        for (index, card) in cards.iter().enumerate() {
            if let Some(group) = groups.get(&index) {
                write_group(db, &mut journal, canvas, group, card, &now)?;
            }
            write_card(
                db,
                &mut journal,
                canvas,
                board,
                card,
                &cards,
                &groups,
                &source,
                &now,
            )?;
        }
        for (&i, group) in &groups {
            if i >= cards.len() {
                let mut geometry = Json::object([]);
                group.frame.add_to(&mut geometry)?;
                journal.patch(db, Table::Region, &group.id, geometry)?;
            }
        }
        for mark in marks {
            let target = mark["target_id"].text();
            if removed.contains(target) || removed_regions.contains(target) {
                journal.remove(
                    db,
                    Table::Setting,
                    &format!("{}{}", store::REVIEW_PREFIX, mark["id"].text()),
                )?;
            }
        }
        for item in existing.iter().rev().filter(|e| removed.contains(e.id())) {
            journal.remove(db, Table::Placement, item.id())?;
        }
        for item in existing.iter().filter(|e| removed.contains(e.id())) {
            if db
                .one(
                    "SELECT 1 FROM placement WHERE content_id=? LIMIT 1",
                    std::slice::from_ref(&item.row["content_id"]),
                )?
                .is_none()
            {
                journal.patch(
                    db,
                    Table::Content,
                    item.row["content_id"].text(),
                    Json::object([("deleted_at", now.as_str().into())]),
                )?;
            }
        }
        for id in &removed_regions {
            for prefix in ["region.title.", "region.pin."] {
                journal.remove(db, Table::Setting, &format!("{prefix}{id}"))?;
            }
            journal.remove(db, Table::Region, id)?;
            if let Some(row) = all_regions.iter().find(|r| r["id"].text() == id)
                && let Some(topic) = row["topic_id"].as_str()
                && db.one("SELECT 1 FROM region WHERE topic_id=? UNION ALL SELECT 1 FROM topic_membership WHERE topic_id=? LIMIT 1",
                    &[topic.into(), topic.into()])?.is_none()
            {
                journal.patch(db, Table::Topic, topic, Json::object([("deleted_at", now.as_str().into())]))?;
            }
        }
        batch = journal.record(
            db,
            canvas,
            if options.create {
                "从 Markdown 创建画板"
            } else {
                "同步 Markdown 画板"
            },
            None,
        )?;
    }
    let status = if !options.apply {
        "preview"
    } else if batch.is_some() {
        "applied"
    } else {
        "unchanged"
    };
    Ok(Json::object([
        ("board_id", board.into()),
        ("canvas_id", canvas.into()),
        ("batch_id", batch.into()),
        ("status", status.into()),
        ("changes", changes.into()),
    ]))
}

fn removals(
    db: &Connection,
    existing: &[Existing],
    nodes: &[Node],
    previous: &[Option<&Existing>],
    canvas: &str,
    prune: bool,
    marks: &[Json],
) -> Result<(HashSet<String>, HashSet<String>)> {
    let incoming: HashMap<_, _> = nodes
        .iter()
        .zip(previous)
        .filter_map(|(node, prior)| Some((prior.as_ref()?.key(), node)))
        .collect();
    let by_id: HashMap<_, _> = existing.iter().map(|e| (e.id(), e)).collect();
    let reviewed: HashSet<_> = marks
        .iter()
        .filter(|m| !store::resolved(m))
        .map(|m| m["target_id"].text())
        .collect();
    let external = db.query("SELECT id,parent_region_id,json_extract(reader_state_json,'$.board_parent') AS parent
        FROM placement WHERE view_id=? UNION ALL SELECT '',parent_region_id,NULL FROM region WHERE view_id=?",
        &[canvas.into(), canvas.into()])?;
    let referenced = db.query(
        "SELECT json_extract(s.value_json,'$.lhs') AS lhs,json_extract(s.value_json,'$.rhs') AS rhs
        FROM semantic_relation r JOIN workspace_settings s
            ON s.key IN ('view.map.relation-pair.'||r.id,'view.map.relation-pair.'||r.current_version_id)
        WHERE r.deleted_at IS NULL AND r.current_version_id IS NOT NULL",
        &[],
    )?;
    let linked: HashSet<_> = referenced
        .iter()
        .flat_map(|row| [row["lhs"].text(), row["rhs"].text()])
        .collect();
    let mut keep = HashSet::new();
    for row in external
        .iter()
        .filter(|r| !by_id.contains_key(r["id"].text()))
    {
        keep.insert(row["parent"].text());
    }
    for item in existing {
        let module_needed = item.state["role"].text() == "module"
            && (reviewed.contains(item.region())
                || external.iter().any(|r| {
                    r["parent_region_id"].text() == item.region()
                        && !by_id.contains_key(r["id"].text())
                }));
        if incoming.contains_key(item.key())
            || reviewed.contains(item.id())
            || linked.contains(item.id())
            || module_needed
            || (!prune && item.protected() && !item.empty_heading())
        {
            keep.insert(item.id());
        }
    }
    for id in keep.clone() {
        let mut next = id;
        while let Some(old) = by_id.get(next) {
            let parent = old.state["board_parent"].text();
            if let Some(new) = incoming.get(old.key()).filter(|_| !old.protected()) {
                let incoming_parent = new.parent.and_then(|pos| previous[pos].map(Existing::id));
                if (new.parent.is_some() && incoming_parent.is_none())
                    || incoming_parent != by_id.get(parent).map(|p| p.id())
                {
                    break;
                }
            }
            if parent.is_empty() || !keep.insert(parent) {
                break;
            }
            next = parent;
        }
    }
    // A retained hand-edited/annotated card also retains its old container.
    let occupied: HashSet<_> = existing
        .iter()
        .filter(|e| keep.contains(e.id()) && (e.protected() || !incoming.contains_key(e.key())))
        .map(Existing::region)
        .collect();
    let mut removed = HashSet::new();
    let mut regions = HashSet::new();
    for item in existing {
        let obsolete = !keep.contains(item.id());
        let module = item.state["role"].text() == "module" && !item.region().is_empty();
        let demoted = module
            && incoming
                .get(item.key())
                .is_some_and(|node| node.role != "module");
        if demoted {
            let blocked = occupied.contains(item.region())
                || reviewed.contains(item.region())
                || external.iter().any(|r| {
                    r["parent_region_id"].text() == item.region()
                        && !by_id.contains_key(r["id"].text())
                });
            if blocked {
                return Err(Error::Conflict(format!(
                    "Section {} still contains retained material",
                    item.key()
                )));
            }
        }
        if module && (demoted || obsolete) {
            if occupied.contains(item.region()) {
                continue;
            }
            regions.insert(item.region().to_owned());
        }
        if obsolete {
            removed.insert(item.id().to_owned());
        }
    }
    Ok((removed, regions))
}

fn layout(
    db: &Connection,
    cards: &mut [Card<'_>],
    groups: &mut HashMap<usize, Group>,
    placements: &[Json],
    regions: &[Json],
    removed: &HashSet<String>,
    removed_regions: &HashSet<String>,
) -> Result<()> {
    let assigned: HashMap<_, _> = cards
        .iter()
        .enumerate()
        .map(|(i, c)| (c.id.clone(), i))
        .collect();
    let group_ids: HashMap<_, _> = groups.iter().map(|(&i, g)| (g.id.clone(), i)).collect();
    let mut obstacles = Vec::new();
    for region in regions {
        let id = region["id"].text();
        if removed_regions.contains(id) {
            continue;
        }
        if let Some(&parent) = group_ids.get(region["parent_region_id"].text()) {
            groups
                .get_mut(&parent)
                .unwrap()
                .reserved
                .push(Frame::read(region));
        } else if !group_ids.contains_key(id) {
            obstacles.push(Frame::read(region));
        }
    }
    for row in placements {
        let id = row["id"].text();
        if removed.contains(id) {
            continue;
        }
        let frame = Frame::read(row);
        if let Some(&i) = assigned.get(id) {
            if cards[i].old.is_some_and(Existing::protected) {
                cards[i].frame = frame;
                groups
                    .get_mut(&cards[i].group)
                    .unwrap()
                    .reserved
                    .push(frame);
            }
        } else if let Some(&i) = group_ids.get(row["parent_region_id"].text()) {
            groups.get_mut(&i).unwrap().reserved.push(frame);
        } else {
            let projected = store::card(db, row.clone())?;
            obstacles.push(Frame {
                w: projected["display_width"].f64().unwrap_or(frame.w),
                h: projected["display_height"].f64().unwrap_or(frame.h),
                ..frame
            });
        }
    }
    let mut order: Vec<_> = groups.keys().copied().collect();
    order.sort_unstable();
    let mut fixed_obstacles = obstacles.clone();
    for &i in &order {
        let group = groups.get_mut(&i).unwrap();
        group.fixed = group.fixed
            || !group.reserved.is_empty()
            || store::setting(db, &format!("region.pin.{}", group.id))? != Json::Null;
        if group.fixed {
            if group
                .reserved
                .iter()
                .enumerate()
                .any(|(i, a)| group.reserved[..i].iter().any(|b| a.intersects(*b, 0.0)))
            {
                return Err(Error::Conflict(
                    "Protected cards or nested regions overlap".into(),
                ));
            }
            if let Some(original) = group.original {
                fixed_obstacles.push(original);
            }
        }
    }
    let mut next_top = HashMap::new();
    for (i, card) in cards.iter_mut().enumerate() {
        let group = groups.get_mut(&card.group).unwrap();
        if !group.fixed && i == card.group {
            group.frame = Frame {
                w: 2.0 * PADDING,
                h: 2.0 * PADDING + 36.0,
                ..Frame::default()
            };
        }
        let original = group.original.unwrap_or_default();
        if card.frame.w == 0.0 {
            let (w, h) = card.node.size();
            let (x, y) = if group.fixed {
                (original.x + PADDING, original.y + PADDING + 36.0)
            } else {
                (PADDING, PADDING + 36.0)
            };
            let y = next_top.get(&card.group).copied().unwrap_or(y);
            let mut candidate = Frame { x, y, w, h };
            if group.fixed {
                candidate = candidate.below(&group.reserved, CARD_GAP);
                if fixed_obstacles
                    .iter()
                    .any(|o| *o != original && candidate.intersects(*o, 0.0))
                {
                    let right =
                        group.reserved.iter().map(|r| r.right()).fold(x, f64::max) + CARD_GAP;
                    candidate = Frame { x: right, y, w, h }.below(&group.reserved, CARD_GAP);
                }
            }
            card.frame = candidate;
            next_top.insert(card.group, candidate.bottom() + CARD_GAP);
            if group.fixed {
                group.reserved.push(candidate);
            }
        }
        group.frame.include(card.frame);
    }
    for &i in order.iter().filter(|&&i| groups[&i].fixed) {
        let group = &groups[&i];
        let outside = obstacles.iter().any(|o| group.frame.intersects(*o, 0.0));
        if outside
            || order.iter().any(|&j| {
                j < i && groups[&j].fixed && group.frame.intersects(groups[&j].frame, 0.0)
            })
        {
            return Err(Error::Conflict(
                "Protected section cannot grow without crossing another fixed object".into(),
            ));
        }
    }
    obstacles.extend(
        order
            .iter()
            .filter_map(|i| groups[i].fixed.then_some(groups[i].frame)),
    );
    let first_width = order
        .iter()
        .enumerate()
        .filter(|(i, _)| i % 2 == 0)
        .map(|(_, group)| groups[group].frame.w)
        .fold(0.0, f64::max);
    let mut tops = [100.0, 100.0];
    let mut offsets = HashMap::new();
    for (pos, i) in order.into_iter().enumerate() {
        let group = groups.get_mut(&i).unwrap();
        if group.fixed {
            continue;
        }
        let lane = pos % 2;
        let x = if lane == 0 {
            80.0
        } else {
            80.0 + first_width + GROUP_GAP
        };
        let frame = Frame {
            x,
            y: tops[lane],
            ..group.frame
        }
        .below(&obstacles, GROUP_GAP);
        offsets.insert(i, (frame.x - group.frame.x, frame.y - group.frame.y));
        tops[lane] = frame.bottom() + GROUP_GAP;
        obstacles.push(frame);
        group.frame = frame;
    }
    for card in cards {
        if let Some((x, y)) = offsets.get(&card.group) {
            card.frame.x += x;
            card.frame.y += y;
        }
    }
    Ok(())
}

struct Source {
    document: String,
    version: String,
}

fn source(
    db: &Connection,
    journal: &mut Journal,
    board: &str,
    title: &str,
    markdown: &str,
    now: &str,
) -> Result<Source> {
    let key = format!("board.source.{board}");
    let state = store::setting(db, &key)?;
    let hash = sha256::hex(markdown.as_bytes());
    if state["sha256"].text() == hash
        && db
            .one(
                "SELECT 1 FROM document_version WHERE id=? AND document_id=?",
                &[state["version"].clone(), state["document"].clone()],
            )?
            .is_some()
    {
        return Ok(Source {
            document: state["document"].text().to_owned(),
            version: state["version"].text().to_owned(),
        });
    }
    // Each imported source is a historical, source-only document, as in native Agent board import.
    let document = uuid(db)?;
    let version = uuid(db)?;
    db.query("INSERT INTO document(id,kind,title,source_only,current_version_id,created_at) VALUES(?,'markdown',?,1,?,?)",
        &[document.as_str().into(), title.into(), version.as_str().into(), now.into()])?;
    db.query("INSERT INTO document_version(id,document_id,ordinal,markdown_text,plain_text,text_sha256,created_at) VALUES(?,?,1,?,?,?,?)",
        &[version.as_str().into(), document.as_str().into(), markdown.into(),markdown.into(),hash.as_str().into(),now.into()])?;
    journal.setting(
        db,
        &key,
        Json::object([
            ("sha256", hash.into()),
            ("document", document.as_str().into()),
            ("version", version.as_str().into()),
        ]),
        now,
    )?;
    Ok(Source { document, version })
}

fn write_group(
    db: &Connection,
    journal: &mut Journal,
    canvas: &str,
    group: &Group,
    card: &Card<'_>,
    now: &str,
) -> Result<()> {
    let title = card
        .old
        .filter(|e| e.protected())
        .map_or(card.node.title.as_str(), |e| e.row["title"].text());
    let mut geometry = Json::object([]);
    group.frame.add_to(&mut geometry)?;
    if group.original.is_none() {
        journal.upsert(
            db,
            Table::Topic,
            group.topic.text(),
            Json::object([
                ("id", group.topic.clone()),
                ("title", title.into()),
                ("description", "".into()),
                ("created_at", now.into()),
                ("deleted_at", Json::Null),
            ]),
        )?;
        for (k, v) in [
            ("id", group.id.as_str().into()),
            ("view_id", canvas.into()),
            ("topic_id", group.topic.clone()),
            ("parent_region_id", Json::Null),
            ("collapsed", 0_i64.into()),
        ] {
            geometry.set(k, v)?;
        }
        journal.upsert(db, Table::Region, &group.id, geometry)?;
    } else {
        journal.patch(db, Table::Region, &group.id, geometry)?;
    }
    let key = format!("region.title.{}", group.id);
    if !group.fixed || store::setting(db, &key)? == Json::Null {
        journal.setting(db, &key, title.into(), now)?;
    }
    Ok(())
}

#[allow(clippy::too_many_arguments)]
fn write_card(
    db: &Connection,
    journal: &mut Journal,
    canvas: &str,
    board: &str,
    card: &Card<'_>,
    cards: &[Card<'_>],
    groups: &HashMap<usize, Group>,
    source: &Source,
    now: &str,
) -> Result<()> {
    let node = card.node;
    let old = card.old;
    let mut state = old.map_or_else(|| Json::object([]), |old| old.state.clone());
    if let Some(old) = old.filter(|e| e.protected()) {
        let mut tags: Vec<_> = state["tags"]
            .array()
            .iter()
            .map(|tag| {
                board_markdown::status(tag["name"].text()).map_or_else(
                    || tag.clone(),
                    |(name, color)| Json::object([("name", name.into()), ("color", color.into())]),
                )
            })
            .collect();
        tags.extend(node.tags.clone());
        state.set("tags", normalize_tags(&tags))?;
        if old.state != state {
            journal.patch(
                db,
                Table::Placement,
                &card.id,
                Json::object([("reader_state_json", state.encode().into())]),
            )?;
        }
        return Ok(());
    }
    let changed = old
        .is_none_or(|e| e.row["title"].text() != node.title || e.row["body"].text() != node.body);
    let group = &groups[&card.group];
    let presentation = match node.role {
        "table" | "diagram" => "standard",
        "note" => "sticky_note",
        _ => "compact_node",
    };
    for (key, value) in [
        ("presentation", presentation.into()),
        ("role", node.role.into()),
        ("source_key", node.key.as_str().into()),
        ("board_id", board.into()),
        ("board_module", group.key.as_str().into()),
        (
            "board_parent",
            node.parent.map(|p| cards[p].id.as_str()).into(),
        ),
        ("tags", node.tags.clone().into()),
        ("source_doc_id", source.document.as_str().into()),
        ("source_version_id", source.version.as_str().into()),
        ("anchor", node.anchor.clone()),
        ("pinned_by_user", false.into()),
    ] {
        state.set(key, value)?;
    }
    if old.is_none() {
        db.query(
            "INSERT INTO content_node(id,kind,created_at,deleted_at) VALUES(?,'idea',?,?)",
            &[card.content.as_str().into(), now.into(), now.into()],
        )?;
        put_setting(
            db,
            &format!("map.seed.map.content.{}", card.content),
            "true",
            now,
        )?;
    }
    if changed {
        let version = uuid(db)?;
        let reference = uuid(db)?;
        db.query("INSERT INTO content_version(id,node_id,ordinal,body_markdown,plain_text,body_sha256,origin_kind,actor_kind,created_at,supersedes_version_id)
            VALUES (?,?,1+coalesce((SELECT max(ordinal) FROM content_version WHERE node_id=?),0),?,?,?,'import','cli',?,?)",
            &[version.as_str().into(),card.content.as_str().into(),card.content.as_str().into(),node.body.as_str().into(),node.body.as_str().into(),
                sha256::hex(node.body.as_bytes()).into(),now.into(),old.map(|e| e.row["current_version_id"].text()).into()])?;
        db.query("INSERT INTO reference_snapshot(id,source_kind,document_version_id,quote_snapshot,created_at) VALUES(?,'document',?,?,?)",
            &[reference.as_str().into(),source.version.as_str().into(),node.anchor["quote"].clone(),now.into()])?;
        db.query("INSERT INTO source_anchor(id,reference_id,segment_order,selector_type,geometry_json) VALUES(?,?,0,'text',?)",
            &[uuid(db)?.into(),reference.as_str().into(),node.anchor.encode().into()])?;
        db.query(
            "INSERT INTO node_origin VALUES(?,?,'synthesis')",
            &[version.as_str().into(), reference.into()],
        )?;
        journal.patch(
            db,
            Table::Content,
            &card.content,
            Json::object([
                ("title", node.title.as_str().into()),
                ("current_version_id", version.into()),
                ("deleted_at", Json::Null),
            ]),
        )?;
    }
    let mut placement = Json::object([
        ("parent_region_id", group.id.as_str().into()),
        ("reader_state_json", state.encode().into()),
    ]);
    card.frame.add_to(&mut placement)?;
    if old.is_none() {
        for (key, value) in [
            ("id", card.id.as_str().into()),
            ("view_id", canvas.into()),
            ("target_kind", "content".into()),
            ("content_id", card.content.as_str().into()),
            ("turn_id", Json::Null),
            ("document_id", Json::Null),
            ("display_mode", "overview".into()),
        ] {
            placement.set(key, value)?;
        }
        journal.upsert(db, Table::Placement, &card.id, placement)
    } else {
        journal.patch(db, Table::Placement, &card.id, placement)
    }
}
