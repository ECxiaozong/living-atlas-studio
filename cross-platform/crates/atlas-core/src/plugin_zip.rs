//! Bounded ZIP32 extraction for local plugin packages (Store and raw DEFLATE).
use crate::{Error, Result, plugins::package_path};
use std::{
    collections::HashSet,
    fs,
    io::{Read, Write},
    path::Path,
};

pub(crate) const MAX_FILES: usize = 20_000;
pub(crate) const MAX_EXPANDED: usize = 200 * 1024 * 1024;
pub(crate) const MAX_ARCHIVE: usize = 100 * 1024 * 1024;

fn invalid() -> Error {
    Error::Invalid("Unsupported, unsafe or damaged ZIP".into())
}

fn bytes(data: &[u8], offset: usize, len: usize) -> Result<&[u8]> {
    data.get(offset..offset.checked_add(len).ok_or_else(invalid)?)
        .ok_or_else(invalid)
}

fn u16_at(data: &[u8], offset: usize) -> Result<usize> {
    Ok(u16::from_le_bytes(bytes(data, offset, 2)?.try_into().unwrap()).into())
}

fn u32_at(data: &[u8], offset: usize) -> Result<usize> {
    Ok(u32::from_le_bytes(bytes(data, offset, 4)?.try_into().unwrap()) as usize)
}

pub(crate) fn extract(data: &[u8], root: &Path) -> Result<()> {
    if !(22..=MAX_ARCHIVE).contains(&data.len()) {
        return Err(invalid());
    }
    let end = (data.len().saturating_sub(65_557)..=data.len() - 22)
        .rev()
        .find(|&i| {
            data[i..].starts_with(b"PK\x05\x06")
                && u16_at(data, i + 20).is_ok_and(|n| i + 22 + n == data.len())
        })
        .ok_or_else(invalid)?;
    let count = u16_at(data, end + 10)?;
    if !(1..=MAX_FILES).contains(&count)
        || u16_at(data, end + 4)? != 0
        || u16_at(data, end + 6)? != 0
        || u16_at(data, end + 8)? != count
    {
        return Err(invalid());
    }
    let start = u32_at(data, end + 16)?;
    let central = bytes(data, start, u32_at(data, end + 12)?)?;
    if start + central.len() != end {
        return Err(invalid());
    }
    let local = &data[..start];
    let mut cursor = 0;
    let mut total = 0usize;
    let mut paths = HashSet::new();
    for _ in 0..count {
        let head = bytes(central, cursor, 46)?;
        let flags = u16_at(head, 8)?;
        let method = u16_at(head, 10)?;
        let mode = (u32_at(head, 38)? >> 16) & 0xf000;
        if !head.starts_with(b"PK\x01\x02")
            || flags & !0x80e != 0
            || !matches!(method, 0 | 8)
            || u16_at(head, 34)? != 0
            || !matches!(mode, 0 | 0x4000 | 0x8000)
        {
            return Err(invalid());
        }
        let name = bytes(central, cursor + 46, u16_at(head, 28)?)?;
        cursor += 46 + name.len() + u16_at(head, 30)? + u16_at(head, 32)?;
        let name = std::str::from_utf8(name).map_err(|_| invalid())?;
        let clean = name.strip_suffix('/').unwrap_or(name);
        if !package_path(clean) || !paths.insert(clean.to_lowercase()) {
            return Err(Error::Invalid(format!(
                "Unsafe or duplicate plugin ZIP path: {name}"
            )));
        }
        let location = u32_at(head, 42)?;
        let mut entry = bytes(local, location, 30)?;
        if !entry.starts_with(b"PK\x03\x04")
            || u16_at(entry, 6)? != flags
            || u16_at(entry, 8)? != method
            || bytes(local, location + 30, u16_at(entry, 26)?)? != name.as_bytes()
        {
            return Err(invalid());
        }
        let size = u32_at(head, 24)?;
        let compressed = u32_at(head, 20)?;
        let expected = u32_at(head, 16)?;
        if flags & 8 == 0
            && (u32_at(entry, 14)? != expected
                || u32_at(entry, 18)? != compressed
                || u32_at(entry, 22)? != size)
        {
            return Err(invalid());
        }
        let offset = location + 30 + name.len() + u16_at(entry, 28)?;
        entry = bytes(local, offset, compressed)?;
        total = total
            .checked_add(size)
            .filter(|&n| n <= MAX_EXPANDED)
            .ok_or_else(invalid)?;
        let directory = name.ends_with('/');
        if (directory && (size != 0 || mode == 0x8000)) || (!directory && mode == 0x4000) {
            return Err(invalid());
        }
        let inflated;
        let contents = if method == 0 {
            if compressed != size {
                return Err(invalid());
            }
            entry
        } else {
            inflated = inflate(entry, size)?;
            &inflated
        };
        if crc32(contents) as usize != expected {
            return Err(invalid());
        }
        let path = root.join(clean);
        if directory {
            fs::create_dir_all(path)?;
            continue;
        }
        fs::create_dir_all(path.parent().ok_or_else(invalid)?)?;
        fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(path)?
            .write_all(contents)?;
    }
    if cursor != central.len() {
        return Err(invalid());
    }
    Ok(())
}

const CRC: [u32; 256] = {
    let mut table = [0; 256];
    let mut i = 0;
    while i < table.len() {
        let mut value = i as u32;
        let mut bit = 0;
        while bit < 8 {
            value = (value >> 1) ^ if value & 1 != 0 { 0xedb88320 } else { 0 };
            bit += 1;
        }
        table[i] = value;
        i += 1;
    }
    table
};

fn crc32(bytes: &[u8]) -> u32 {
    !update_crc(!0, bytes)
}

pub(crate) fn update_crc(crc: u32, bytes: &[u8]) -> u32 {
    bytes.iter().fold(crc, |crc, byte| {
        (crc >> 8) ^ CRC[((crc ^ u32::from(*byte)) & 255) as usize]
    })
}

struct Bits<R> {
    input: R,
    byte: u8,
    left: u8,
}
impl<R: Read> Bits<R> {
    fn read(&mut self, count: usize) -> Result<usize> {
        let mut value = 0;
        for index in 0..count {
            if self.left == 0 {
                self.input
                    .read_exact(std::slice::from_mut(&mut self.byte))?;
                self.left = 8;
            }
            value |= usize::from(self.byte & 1) << index;
            self.byte >>= 1;
            self.left -= 1;
        }
        Ok(value)
    }
    fn stored(&mut self, out: &mut Window<impl Write>) -> Result<()> {
        self.left = 0;
        let mut header = [0; 4];
        self.input.read_exact(&mut header)?;
        let count = u16::from_le_bytes([header[0], header[1]]);
        if u16::from_le_bytes([header[2], header[3]]) != !count {
            return Err(invalid());
        }
        let mut remaining = usize::from(count);
        let mut chunk = [0; 4096];
        while remaining > 0 {
            let size = remaining.min(chunk.len());
            self.input.read_exact(&mut chunk[..size])?;
            for &byte in &chunk[..size] {
                out.push(byte)?;
            }
            remaining -= size;
        }
        Ok(())
    }
}

// The DEFLATE dictionary is the last 32 KiB. Flush every full window
// while retaining it for backreferences in the next part of the stream.
struct Window<W> {
    output: W,
    limit: usize,
    written: usize,
    buffer: [u8; 32768],
}
impl<W: Write> Window<W> {
    fn push(&mut self, byte: u8) -> Result<()> {
        if self.written == self.limit {
            return Err(invalid());
        }
        let index = self.written % self.buffer.len();
        self.buffer[index] = byte;
        self.written += 1;
        if index + 1 == self.buffer.len() {
            self.output.write_all(&self.buffer)?;
        }
        Ok(())
    }

    fn copy(&mut self, distance: usize, length: usize) -> Result<()> {
        if distance > self.written || length > self.limit - self.written {
            return Err(invalid());
        }
        for _ in 0..length {
            self.push(self.buffer[(self.written - distance) % self.buffer.len()])?;
        }
        Ok(())
    }

    fn finish(mut self) -> Result<()> {
        if self.written != self.limit {
            return Err(invalid());
        }
        self.output
            .write_all(&self.buffer[..self.written % self.buffer.len()])?;
        Ok(())
    }
}

struct Huffman {
    counts: [usize; 16],
    symbols: Vec<usize>,
}
impl Huffman {
    fn new(lengths: &[usize]) -> Result<Self> {
        let mut counts = [0; 16];
        for &len in lengths {
            if len > 15 {
                return Err(invalid());
            }
            if len != 0 {
                counts[len] += 1;
            }
        }
        let mut available = 1usize;
        for count in &counts[1..] {
            available = (available * 2).checked_sub(*count).ok_or_else(invalid)?;
        }
        let symbols = (1..=15)
            .flat_map(|len| {
                lengths
                    .iter()
                    .enumerate()
                    .filter_map(move |(s, &n)| (n == len).then_some(s))
            })
            .collect();
        Ok(Self { counts, symbols })
    }

    fn read(&self, bits: &mut Bits<impl Read>) -> Result<usize> {
        let (mut code, mut first, mut offset) = (0, 0, 0);
        for &count in &self.counts[1..] {
            code = (code << 1) | bits.read(1)?;
            if code >= first && code - first < count {
                return Ok(self.symbols[offset + code - first]);
            }
            first = (first + count) << 1;
            offset += count;
        }
        Err(invalid())
    }
}

fn trees(bits: &mut Bits<impl Read>, kind: usize) -> Result<(Huffman, Huffman)> {
    if kind == 1 {
        let lengths: Vec<_> = (0..288)
            .map(|i| match i {
                0..=143 => 8,
                144..=255 => 9,
                256..=279 => 7,
                _ => 8,
            })
            .collect();
        return Ok((Huffman::new(&lengths)?, Huffman::new(&[5; 32])?));
    }
    if kind != 2 {
        return Err(invalid());
    }
    let literals = bits.read(5)? + 257;
    let distances = bits.read(5)? + 1;
    let codes = bits.read(4)? + 4;
    if literals > 286 {
        return Err(invalid());
    }
    let order = [
        16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
    ];
    let mut code_lengths = [0; 19];
    for &index in &order[..codes] {
        code_lengths[index] = bits.read(3)?;
    }
    let tree = Huffman::new(&code_lengths)?;
    let total = literals + distances;
    let mut lengths = Vec::with_capacity(total);
    while lengths.len() < total {
        let symbol = tree.read(bits)?;
        let (length, count) = match symbol {
            0..=15 => (symbol, 1),
            16 => (*lengths.last().ok_or_else(invalid)?, bits.read(2)? + 3),
            17 => (0, bits.read(3)? + 3),
            18 => (0, bits.read(7)? + 11),
            _ => return Err(invalid()),
        };
        if count > total - lengths.len() {
            return Err(invalid());
        }
        lengths.resize(lengths.len() + count, length);
    }
    if lengths[256] == 0 {
        return Err(invalid());
    }
    Ok((
        Huffman::new(&lengths[..literals])?,
        Huffman::new(&lengths[literals..])?,
    ))
}

fn inflate(data: &[u8], limit: usize) -> Result<Vec<u8>> {
    let mut out = Vec::with_capacity(limit.min(65_536));
    inflate_to(data, limit, &mut out)?;
    Ok(out)
}

pub(crate) fn inflate_to(input: impl Read, limit: usize, output: impl Write) -> Result<()> {
    const LENGTH: [usize; 29] = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115,
        131, 163, 195, 227, 258,
    ];
    const DISTANCE: [usize; 30] = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537,
        2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
    ];
    let mut bits = Bits {
        input,
        byte: 0,
        left: 0,
    };
    let mut out = Window {
        output,
        limit,
        written: 0,
        buffer: [0; 32768],
    };
    loop {
        let last = bits.read(1)? != 0;
        let kind = bits.read(2)?;
        if kind == 0 {
            bits.stored(&mut out)?;
        } else {
            let (literal, distance) = trees(&mut bits, kind)?;
            loop {
                let symbol = literal.read(&mut bits)?;
                match symbol {
                    0..=255 => out.push(symbol as u8)?,
                    256 => break,
                    257..=285 => {
                        let index = symbol - 257;
                        let extra = if index < 8 || index == 28 {
                            0
                        } else {
                            index / 4 - 1
                        };
                        let length = LENGTH[index] + bits.read(extra)?;
                        let index = distance.read(&mut bits)?;
                        let base = DISTANCE.get(index).ok_or_else(invalid)?;
                        let distance = base + bits.read((index / 2).saturating_sub(1))?;
                        out.copy(distance, length)?;
                    }
                    _ => return Err(invalid()),
                }
            }
        }
        if last {
            break;
        }
    }
    if bits.input.read(&mut [0])? != 0 {
        return Err(invalid());
    }
    out.finish()
}
