//! QR Code Model 2, Byte mode, versions 1–5 at error correction level L.
use std::fmt::Write;

use crate::{Error, Result};

const QUIET: usize = 4;
// Data and parity codewords. Each of these versions has one RS block.
const BLOCKS: [(usize, usize); 5] = [(19, 7), (34, 10), (55, 15), (80, 20), (108, 26)];

#[derive(Clone)]
pub struct QrCode {
    size: usize,
    modules: Vec<bool>,
}

impl QrCode {
    /// Encodes up to 106 bytes. URLs should be ASCII (percent-encode non-ASCII components).
    pub fn encode(bytes: &[u8]) -> Result<Self> {
        let (version, &(data_len, ecc_len)) = BLOCKS
            .iter()
            .enumerate()
            .find(|(_, (data, _))| bytes.len() <= data - 2)
            .map(|(index, block)| (index + 1, block))
            .ok_or_else(|| Error::Invalid("QR Code input exceeds 106 bytes".into()))?;
        // The 4-bit mode, 8-bit byte count, and 4-bit terminator use two bytes.
        let count = bytes.len() as u8;
        let mut codewords = Vec::with_capacity(data_len + ecc_len);
        codewords.push(0x40 | (count >> 4));
        let mut pending = count << 4;
        for &byte in bytes {
            codewords.push(pending | (byte >> 4));
            pending = byte << 4;
        }
        codewords.push(pending);
        codewords.extend(
            [0xEC, 0x11]
                .into_iter()
                .cycle()
                .take(data_len - codewords.len()),
        );
        codewords.extend(reed_solomon(&codewords, ecc_len));

        let (base, reserved) = Self::patterns(version);
        let mut best = None;
        for mask in 0..8 {
            let mut candidate = base.clone();
            candidate.place_data(&reserved, &codewords, mask);
            candidate.format(mask, |qr, x, y, dark| qr.set(x, y, dark));
            let score = candidate.penalty();
            if best.as_ref().is_none_or(|(previous, _)| score < *previous) {
                best = Some((score, candidate));
            }
        }
        Ok(best.expect("eight QR masks").1)
    }

    pub fn size(&self) -> usize {
        self.size
    }

    pub fn to_svg(&self) -> String {
        let side = self.size + 2 * QUIET;
        let mut svg = format!(
            r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {side} {side}" shape-rendering="crispEdges"><path fill="#fff" d="M0 0h{side}v{side}H0z"/><path fill="#181410" d=""##
        );
        for y in 0..self.size {
            let row = &self.modules[y * self.size..(y + 1) * self.size];
            let mut x = 0;
            for run in row.chunk_by(|a, b| a == b) {
                if run[0] {
                    let width = run.len();
                    let _ = write!(svg, "M{} {}h{width}v1h-{width}z", x + QUIET, y + QUIET);
                }
                x += run.len();
            }
        }
        svg.push_str("\"/></svg>");
        svg
    }

    /// Packs two module rows per line with Unicode half-blocks. Use ANSI for a light
    /// background on either terminal theme, or disable it for plain text on light paper.
    pub fn to_terminal(&self, ansi: bool) -> String {
        let side = self.size + 2 * QUIET;
        let module = |x: usize, y: usize| {
            (QUIET..side - QUIET).contains(&x)
                && (QUIET..side - QUIET).contains(&y)
                && self.get(x - QUIET, y - QUIET)
        };
        let mut out = String::new();
        for y in (0..side).step_by(2) {
            if ansi {
                out.push_str("\x1b[30;107m");
            }
            for x in 0..side {
                out.push(match (module(x, y), module(x, y + 1)) {
                    (true, true) => '█',
                    (true, false) => '▀',
                    (false, true) => '▄',
                    (false, false) => ' ',
                });
            }
            if ansi {
                out.push_str("\x1b[0m");
            }
            out.push('\n');
        }
        out
    }

    fn get(&self, x: usize, y: usize) -> bool {
        self.modules[y * self.size + x]
    }

    fn set(&mut self, x: usize, y: usize, dark: bool) {
        self.modules[y * self.size + x] = dark;
    }

    fn patterns(version: usize) -> (Self, Vec<bool>) {
        let size = version * 4 + 17;
        let mut qr = Self {
            size,
            modules: vec![false; size * size],
        };
        let mut reserved = vec![false; size * size];
        let mut put = |qr: &mut Self, x, y, dark| {
            reserved[y * size + x] = true;
            qr.set(x, y, dark);
        };
        for i in 0..size {
            put(&mut qr, 6, i, i % 2 == 0);
            put(&mut qr, i, 6, i % 2 == 0);
        }
        for (cx, cy) in [(3, 3), (size - 4, 3), (3, size - 4)] {
            // The outermost ring is the light separator, clipped at the symbol edges.
            for y in cy.saturating_sub(4)..=(cy + 4).min(size - 1) {
                for x in cx.saturating_sub(4)..=(cx + 4).min(size - 1) {
                    let radius = x.abs_diff(cx).max(y.abs_diff(cy));
                    put(&mut qr, x, y, matches!(radius, 0 | 1 | 3));
                }
            }
        }
        if version > 1 {
            let center = size - 7;
            for y in center - 2..=center + 2 {
                for x in center - 2..=center + 2 {
                    put(
                        &mut qr,
                        x,
                        y,
                        x.abs_diff(center).max(y.abs_diff(center)) != 1,
                    );
                }
            }
        }
        qr.format(0, put);
        (qr, reserved)
    }

    fn format(&mut self, mask: usize, mut put: impl FnMut(&mut Self, usize, usize, bool)) {
        let size = self.size;
        let data = 0b01000 | mask; // Level L followed by the mask ID.
        let mut remainder = data << 10;
        for i in (10..=14).rev() {
            if remainder & (1 << i) != 0 {
                remainder ^= 0x537 << (i - 10);
            }
        }
        let bits = ((data << 10) | remainder) ^ 0x5412;
        for i in 0..15 {
            let dark = bits & (1 << i) != 0;
            let (x, y) = match i {
                0..=5 => (8, i),
                6..=7 => (8, i + 1),
                8 => (7, 8),
                _ => (14 - i, 8),
            };
            put(self, x, y, dark);
            if i < 8 {
                put(self, size - 1 - i, 8, dark);
            } else {
                put(self, 8, size - 15 + i, dark);
            }
        }
        put(self, 8, size - 8, true);
    }

    fn place_data(&mut self, reserved: &[bool], codewords: &[u8], mask: usize) {
        let mut index = 0;
        let mut right = self.size - 1;
        let mut upward = true;
        while right > 0 {
            if right == 6 {
                right -= 1;
            }
            for offset in 0..self.size {
                let y = if upward {
                    self.size - 1 - offset
                } else {
                    offset
                };
                for x in [right, right - 1] {
                    if reserved[y * self.size + x] {
                        continue;
                    }
                    // The final remainder modules carry zero before masking.
                    let bit =
                        codewords.get(index / 8).copied().unwrap_or(0) & (0x80 >> (index % 8)) != 0;
                    self.set(x, y, bit ^ mask_at(mask, x, y));
                    index += 1;
                }
            }
            upward = !upward;
            right = right.saturating_sub(2);
        }
    }

    fn penalty(&self) -> usize {
        let mut score = 0;
        for i in 0..self.size {
            score += line_penalty((0..self.size).map(|j| self.get(j, i)), self.size);
            score += line_penalty((0..self.size).map(|j| self.get(i, j)), self.size);
        }
        for y in 1..self.size {
            for x in 1..self.size {
                let color = self.get(x, y);
                if self.get(x - 1, y) == color
                    && self.get(x, y - 1) == color
                    && self.get(x - 1, y - 1) == color
                {
                    score += 3;
                }
            }
        }
        let dark = self.modules.iter().filter(|&&module| module).count();
        let total = self.modules.len();
        score + 10 * ((20 * dark).abs_diff(10 * total) / total)
    }
}

fn mask_at(mask: usize, x: usize, y: usize) -> bool {
    match mask {
        0 => (x + y).is_multiple_of(2),
        1 => y.is_multiple_of(2),
        2 => x.is_multiple_of(3),
        3 => (x + y).is_multiple_of(3),
        4 => (y / 2 + x / 3).is_multiple_of(2),
        5 => x * y % 2 + x * y % 3 == 0,
        6 => (x * y % 2 + x * y % 3).is_multiple_of(2),
        7 => ((x + y) % 2 + x * y % 3).is_multiple_of(2),
        _ => unreachable!("QR mask must be in 0..8"),
    }
}

fn line_penalty(line: impl Iterator<Item = bool>, size: usize) -> usize {
    let mut score = 0;
    let mut runs = vec![(false, size)];
    for color in line {
        let last = runs.last_mut().expect("light border run");
        if last.0 == color {
            last.1 += 1;
        } else {
            runs.push((color, 1));
        }
    }
    let last = runs.len() - 1;
    for (i, &(dark, length)) in runs.iter().enumerate() {
        // Ignore the synthetic light border for the long-run penalty.
        let length = length - if !dark && i == 0 { size } else { 0 };
        if length >= 5 {
            score += length - 2;
        }
    }
    if runs[last].0 {
        runs.push((false, size));
    } else {
        runs[last].1 += size;
    }
    for w in runs.windows(7) {
        let unit = w[1].1;
        if w[1].0 && w[2].1 == unit && w[3].1 == 3 * unit && w[4].1 == unit && w[5].1 == unit {
            // Count each side that supplies a four-unit light margin.
            score += 40 * usize::from(w[0].1 >= 4 * unit && w[6].1 >= unit);
            score += 40 * usize::from(w[6].1 >= 4 * unit && w[0].1 >= unit);
        }
    }
    score
}

fn reed_solomon(data: &[u8], degree: usize) -> Vec<u8> {
    // Build the monic generator with roots alpha^0 through alpha^(degree - 1).
    let mut generator = vec![1];
    let mut root = 1;
    for _ in 0..degree {
        let mut next = vec![0; generator.len() + 1];
        for (i, &coefficient) in generator.iter().enumerate() {
            next[i] ^= coefficient;
            next[i + 1] ^= gf_mul(coefficient, root);
        }
        generator = next;
        root = gf_mul(root, 2);
    }
    let mut remainder = vec![0; degree];
    for &byte in data {
        let factor = byte ^ remainder[0];
        remainder.rotate_left(1);
        remainder[degree - 1] = 0;
        for (value, &coefficient) in remainder.iter_mut().zip(&generator[1..]) {
            *value ^= gf_mul(coefficient, factor);
        }
    }
    remainder
}

fn gf_mul(mut a: u8, mut b: u8) -> u8 {
    let mut result = 0;
    while b != 0 {
        if b & 1 != 0 {
            result ^= a;
        }
        a = (a << 1) ^ if a & 0x80 != 0 { 0x1D } else { 0 };
        b >>= 1;
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    const LEVEL_L: [usize; 8] = [
        0x77C4, 0x72F3, 0x7DAA, 0x789D, 0x662F, 0x6318, 0x6C41, 0x6976,
    ];

    #[test]
    fn url_lengths_choose_smallest_version_and_keep_function_patterns() {
        for (len, size) in [
            (10, 21),
            (17, 21),
            (18, 25),
            (32, 25),
            (33, 29),
            (54, 33),
            (80, 37),
            (106, 37),
        ] {
            let url = format!("http://a/{}", "x".repeat(len - 9));
            let qr = QrCode::encode(url.as_bytes()).unwrap();
            assert_eq!(qr.size(), size);
            for (left, top) in [(0, 0), (size - 7, 0), (0, size - 7)] {
                for y in 0usize..7 {
                    for x in 0usize..7 {
                        let radius = x.abs_diff(3).max(y.abs_diff(3));
                        assert_eq!(qr.get(left + x, top + y), radius != 2);
                    }
                }
            }
            for i in 8..size - 8 {
                assert_eq!(qr.get(i, 6), i % 2 == 0);
                assert_eq!(qr.get(6, i), i % 2 == 0);
            }
            assert!(qr.get(8, size - 8));
            let first = (0..6)
                .map(|i| qr.get(8, i))
                .chain([qr.get(8, 7), qr.get(8, 8), qr.get(7, 8)])
                .chain((0..6).rev().map(|i| qr.get(i, 8)));
            let second = (0..8)
                .map(|i| qr.get(size - 1 - i, 8))
                .chain((size - 7..size).map(|i| qr.get(8, i)));
            let bits = |(i, dark)| usize::from(dark) << i;
            let format = first.enumerate().map(bits).sum();
            assert!(LEVEL_L.contains(&format));
            assert_eq!(format, second.enumerate().map(bits).sum());
        }
    }

    #[test]
    fn output_has_a_four_module_quiet_zone() {
        let qr = QrCode::encode(b"http://a/").unwrap();
        let svg = qr.to_svg();
        assert!(svg.starts_with(r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 29 29""#));
        assert!(svg.contains("M4 4h7v1h-7z"));
        assert!(svg.ends_with("\"/></svg>"));
        let terminal = qr.to_terminal(false);
        let rows: Vec<_> = terminal.lines().collect();
        assert_eq!(rows.len(), 15);
        assert!(rows.iter().all(|row| row.chars().count() == 29
            && row.starts_with("    ")
            && row.ends_with("    ")
            && row.chars().all(|c| " █▀▄".contains(c))));
        assert!(
            rows[..2]
                .iter()
                .chain(&rows[13..])
                .all(|row| row.trim().is_empty())
        );
        assert!(rows[2].starts_with("    █▀▀▀▀▀█"));
        assert!(qr.to_terminal(true).starts_with("\x1b[30;107m"));
    }

    #[test]
    fn reports_input_over_capacity() {
        let Err(error) = QrCode::encode(&[b'a'; 107]) else {
            panic!("overlong input accepted");
        };
        assert_eq!(error.to_string(), "QR Code input exceeds 106 bytes");
    }
}
