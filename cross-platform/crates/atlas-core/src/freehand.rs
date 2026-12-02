//! Midpoint-quadratic outlines used by the native CanvasSketchGeometry renderer.
use crate::json::Json;
use std::fmt::Write;

pub(crate) fn path(points: &[Json], width: f64) -> String {
    let mut last_pressure = points.iter().find_map(|p| p["p"].f64());
    let points: Vec<_> = points
        .iter()
        .filter_map(|p| {
            last_pressure = p["p"].f64().or(last_pressure).map(|p| p.clamp(0.05, 1.0));
            Some((p["x"].f64()?, p["y"].f64()?, last_pressure))
        })
        .collect();
    let Some(end) = points.len().checked_sub(1) else {
        return String::new();
    };
    let smooth = |i: usize| {
        let (x, y, _) = points[i];
        if end < 3 || i == 0 || i == end {
            return (x, y);
        }
        (
            0.2 * points[i - 1].0 + 0.6 * x + 0.2 * points[i + 1].0,
            0.2 * points[i - 1].1 + 0.6 * y + 0.2 * points[i + 1].1,
        )
    };
    let base = (width * 0.68).max(0.9);
    let mut radius = base * 0.68;
    let mut left = Vec::with_capacity(points.len() * 2);
    let mut right = Vec::with_capacity(points.len());
    for (i, &(_, _, pressure)) in points.iter().enumerate() {
        let prev = i.saturating_sub(1);
        let next = (i + 1).min(end);
        let (x, y) = smooth(i);
        let (px, py) = smooth(prev);
        let (qx, qy) = smooth(next);
        let (dx, dy) = (qx - px, qy - py);
        let len = dx.hypot(dy);
        let (nx, ny) = if len > 0.0001 {
            (-dy / len, dx / len)
        } else {
            (0.0, 1.0)
        };
        let taper = match i {
            0 => 0.48,
            _ if i == end => 0.36,
            1 if end >= 4 => 0.78,
            _ if end >= 4 && i + 1 == end => 0.72,
            _ => 1.0,
        };
        radius = if let Some(p) = pressure {
            let p = 0.2 * points[prev].2.unwrap_or(p) + 0.6 * p + 0.2 * points[next].2.unwrap_or(p);
            base * (0.26 + 1.42 * p.powf(0.72)) * (0.75 + 0.25 * taper)
        } else {
            let step = if i == 0 { 4.0 } else { (x - px).hypot(y - py) };
            0.45 * radius + 0.55 * base * (1.24 - step / 42.0).clamp(0.56, 1.22) * taper
        };
        left.push((x + nx * radius, y + ny * radius));
        right.push((x - nx * radius, y - ny * radius));
    }
    let (x, y, _) = points[0];
    if points.iter().all(|p| p.0 == x && p.1 == y) {
        return format!(
            "M{} {y}a{radius} {radius} 0 1 0 {} 0a{radius} {radius} 0 1 0 {} 0Z",
            x - radius,
            2.0 * radius,
            -2.0 * radius
        );
    }
    left.extend(right.into_iter().rev());
    let first = left[0];
    let last = left[left.len() - 1];
    let mut result = format!("M{},{}", (first.0 + last.0) / 2.0, (first.1 + last.1) / 2.0);
    for (i, (x, y)) in left.iter().enumerate() {
        let next = left[(i + 1) % left.len()];
        write!(
            result,
            "Q{x},{y} {},{}",
            (x + next.0) / 2.0,
            (y + next.1) / 2.0
        )
        .unwrap();
    }
    result.push('Z');
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exported_outline_uses_smoothed_pressure_and_legacy_velocity() {
        let points = |pressure: Option<f64>| {
            (0..7)
                .map(|i| {
                    let mut point = Json::object([("x", (i * 8_i64).into()), ("y", 0_i64.into())]);
                    if let Some(p) = pressure {
                        point.set("p", p).unwrap();
                    }
                    point
                })
                .collect::<Vec<_>>()
        };
        let radius = |path: &str| {
            path.split('Q')
                .nth(4)
                .unwrap()
                .split(' ')
                .next()
                .unwrap()
                .split(',')
                .nth(1)
                .unwrap()
                .parse::<f64>()
                .unwrap()
        };
        let low = path(&points(Some(0.05)), 3.0);
        let mut peak = points(Some(0.05));
        peak[3].set("p", 1.0).unwrap();
        let expected = 3.0 * 0.68 * (0.26 + 1.42 * 0.62_f64.powf(0.72));
        assert!((radius(&path(&peak, 3.0)) - expected).abs() < 1e-9);
        let high = path(&points(Some(1.0)), 3.0);
        assert!(radius(&high) > 2.0 * radius(&low));
        let legacy = path(&points(None), 3.0);
        assert_ne!(legacy, low);
        assert_eq!(legacy.matches('Q').count(), 14);
        assert!(legacy.ends_with('Z'));
    }
}
