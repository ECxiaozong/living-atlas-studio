//! The workspace stores Swift Codable values, including full-width UInt64 sketch seeds.
//! Keep numeric lexemes intact so unrelated reader-state fields survive a write.
use crate::{Error, Result};
use std::{collections::BTreeMap, fmt::Write, ops::Index};

#[derive(Clone, Debug, Default, PartialEq)]
pub enum Json {
    #[default]
    Null,
    Bool(bool),
    Number(String),
    String(String),
    Array(Vec<Json>),
    Object(BTreeMap<String, Json>),
}

impl Json {
    pub fn object<const N: usize>(pairs: [(&str, Json); N]) -> Self {
        Self::Object(pairs.into_iter().map(|(k, v)| (k.into(), v)).collect())
    }

    pub fn parse(text: &str) -> Result<Self> {
        let mut parser = Parser { text, offset: 0 };
        let value = parser.value(0)?;
        parser.whitespace();
        if parser.offset != text.len() {
            return Err(parser.error());
        }
        Ok(value)
    }

    pub fn as_str(&self) -> Option<&str> {
        if let Self::String(s) = self {
            Some(s)
        } else {
            None
        }
    }

    pub fn text(&self) -> &str {
        self.as_str().unwrap_or_default()
    }

    pub fn as_bool(&self) -> Option<bool> {
        if let Self::Bool(b) = self {
            Some(*b)
        } else {
            None
        }
    }

    pub fn array(&self) -> &[Self] {
        if let Self::Array(a) = self { a } else { &[] }
    }

    pub fn fields(&self) -> Option<&BTreeMap<String, Self>> {
        if let Self::Object(o) = self {
            Some(o)
        } else {
            None
        }
    }

    pub fn fields_mut(&mut self) -> Result<&mut BTreeMap<String, Self>> {
        if let Self::Object(o) = self {
            Ok(o)
        } else {
            Err(Error::Invalid("Expected a JSON object".into()))
        }
    }

    pub fn set(&mut self, key: &str, value: impl Into<Self>) -> Result<()> {
        self.fields_mut()?.insert(key.into(), value.into());
        Ok(())
    }

    pub fn f64(&self) -> Option<f64> {
        if let Self::Number(n) = self {
            n.parse::<f64>().ok().filter(|v| v.is_finite())
        } else {
            None
        }
    }

    pub fn i64(&self) -> Option<i64> {
        if let Self::Number(n) = self {
            n.parse().ok()
        } else {
            None
        }
    }

    pub fn encode(&self) -> String {
        let mut result = String::new();
        self.write_to(&mut result);
        result
    }

    fn write_to(&self, out: &mut String) {
        match self {
            Self::Null => out.push_str("null"),
            Self::Bool(v) => out.push_str(if *v { "true" } else { "false" }),
            Self::Number(v) => out.push_str(v),
            Self::String(v) => quote(out, v),
            Self::Array(values) => {
                out.push('[');
                for (i, value) in values.iter().enumerate() {
                    if i != 0 {
                        out.push(',');
                    }
                    value.write_to(out);
                }
                out.push(']');
            }
            Self::Object(fields) => {
                out.push('{');
                for (i, (key, value)) in fields.iter().enumerate() {
                    if i != 0 {
                        out.push(',');
                    }
                    quote(out, key);
                    out.push(':');
                    value.write_to(out);
                }
                out.push('}');
            }
        }
    }
}

impl Index<&str> for Json {
    type Output = Self;
    fn index(&self, key: &str) -> &Self {
        self.fields()
            .and_then(|m| m.get(key))
            .unwrap_or(&Self::Null)
    }
}
impl From<&str> for Json {
    fn from(s: &str) -> Self {
        Self::String(s.into())
    }
}
impl From<String> for Json {
    fn from(s: String) -> Self {
        Self::String(s)
    }
}
impl From<bool> for Json {
    fn from(b: bool) -> Self {
        Self::Bool(b)
    }
}
impl From<i64> for Json {
    fn from(n: i64) -> Self {
        Self::Number(n.to_string())
    }
}
impl From<usize> for Json {
    fn from(n: usize) -> Self {
        Self::Number(n.to_string())
    }
}
impl From<f64> for Json {
    fn from(n: f64) -> Self {
        if n.is_finite() {
            Self::Number(n.to_string())
        } else {
            Self::Null
        }
    }
}
impl<T: Into<Json>> From<Option<T>> for Json {
    fn from(v: Option<T>) -> Self {
        v.map(Into::into).unwrap_or_default()
    }
}
impl From<Vec<Json>> for Json {
    fn from(v: Vec<Json>) -> Self {
        Self::Array(v)
    }
}

fn quote(out: &mut String, value: &str) {
    out.push('"');
    for ch in value.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if c < ' ' => {
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
}

struct Parser<'a> {
    text: &'a str,
    offset: usize,
}
impl Parser<'_> {
    fn error(&self) -> Error {
        Error::Invalid(format!("Invalid JSON at byte {}", self.offset))
    }
    fn peek(&self) -> Option<u8> {
        self.text.as_bytes().get(self.offset).copied()
    }
    fn eat(&mut self, b: u8) -> bool {
        if self.peek() == Some(b) {
            self.offset += 1;
            true
        } else {
            false
        }
    }
    fn need(&mut self, b: u8) -> Result<()> {
        if self.eat(b) {
            Ok(())
        } else {
            Err(self.error())
        }
    }
    fn whitespace(&mut self) {
        while matches!(self.peek(), Some(b' ' | b'\t' | b'\r' | b'\n')) {
            self.offset += 1;
        }
    }
    fn value(&mut self, depth: usize) -> Result<Json> {
        if depth > 128 {
            return Err(self.error());
        }
        self.whitespace();
        match self.peek() {
            Some(b'"') => Ok(self.string()?.into()),
            Some(b'[') => {
                self.offset += 1;
                let mut items = Vec::new();
                self.whitespace();
                if !self.eat(b']') {
                    loop {
                        items.push(self.value(depth + 1)?);
                        self.whitespace();
                        if self.eat(b']') {
                            break;
                        }
                        self.need(b',')?;
                    }
                }
                Ok(items.into())
            }
            Some(b'{') => {
                self.offset += 1;
                let mut fields = BTreeMap::new();
                self.whitespace();
                if !self.eat(b'}') {
                    loop {
                        self.whitespace();
                        let key = self.string()?;
                        self.whitespace();
                        self.need(b':')?;
                        fields.insert(key, self.value(depth + 1)?);
                        self.whitespace();
                        if self.eat(b'}') {
                            break;
                        }
                        self.need(b',')?;
                    }
                }
                Ok(Json::Object(fields))
            }
            Some(b'-' | b'0'..=b'9') => self.number(),
            _ => {
                for (literal, value) in [
                    ("null", Json::Null),
                    ("true", true.into()),
                    ("false", false.into()),
                ] {
                    if self.text[self.offset..].starts_with(literal) {
                        self.offset += literal.len();
                        return Ok(value);
                    }
                }
                Err(self.error())
            }
        }
    }

    fn digits(&mut self) -> Result<()> {
        let start = self.offset;
        while matches!(self.peek(), Some(b'0'..=b'9')) {
            self.offset += 1;
        }
        if self.offset == start {
            Err(self.error())
        } else {
            Ok(())
        }
    }

    fn number(&mut self) -> Result<Json> {
        let start = self.offset;
        self.eat(b'-');
        if !self.eat(b'0') {
            self.digits()?;
        }
        if self.eat(b'.') {
            self.digits()?;
        }
        if self.eat(b'e') || self.eat(b'E') {
            if !self.eat(b'+') {
                self.eat(b'-');
            }
            self.digits()?;
        }
        Ok(Json::Number(self.text[start..self.offset].into()))
    }

    fn hex(&mut self) -> Result<u32> {
        let bytes = self
            .text
            .as_bytes()
            .get(self.offset..self.offset + 4)
            .ok_or_else(|| self.error())?;
        let mut value = 0;
        for byte in bytes {
            value = value * 16 + (*byte as char).to_digit(16).ok_or_else(|| self.error())?;
        }
        self.offset += 4;
        Ok(value)
    }

    fn string(&mut self) -> Result<String> {
        self.need(b'"')?;
        let mut out = String::new();
        loop {
            match self.peek() {
                Some(b'"') => {
                    self.offset += 1;
                    return Ok(out);
                }
                Some(b'\\') => {
                    self.offset += 1;
                    let esc = self.peek().ok_or_else(|| self.error())?;
                    self.offset += 1;
                    let ch = match esc {
                        b'"' | b'\\' | b'/' => esc as char,
                        b'b' => '\u{8}',
                        b'f' => '\u{c}',
                        b'n' => '\n',
                        b'r' => '\r',
                        b't' => '\t',
                        b'u' => {
                            let mut code = self.hex()?;
                            if (0xd800..=0xdbff).contains(&code) {
                                self.need(b'\\')?;
                                self.need(b'u')?;
                                let low = self.hex()?;
                                if !(0xdc00..=0xdfff).contains(&low) {
                                    return Err(self.error());
                                }
                                code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00);
                            }
                            char::from_u32(code).ok_or_else(|| self.error())?
                        }
                        _ => return Err(self.error()),
                    };
                    out.push(ch);
                }
                Some(32..) => {
                    let ch = self.text[self.offset..]
                        .chars()
                        .next()
                        .ok_or_else(|| self.error())?;
                    self.offset += ch.len_utf8();
                    out.push(ch);
                }
                _ => return Err(self.error()),
            }
        }
    }
}
