pub mod archive;
pub mod board_diff;
pub mod board_doctor;
mod board_history;

mod board_markdown;
pub mod board_outline;
pub mod board_sync;

pub mod export;
pub mod export_html;
pub mod export_obsidian;
pub use export_obsidian::{
    ObsidianExportSummary, export_obsidian_vault, export_obsidian_vault_zip,
    export_single_card_obsidian, write_obsidian_vault_dir,
};
mod freehand;

pub mod json;
pub mod mutations;
mod plugin_zip;
pub mod plugins;
pub mod qr;

pub mod search;
pub mod sha256;
pub mod sqlite;
pub mod store;
pub mod tags;
pub mod templates;
pub mod widget;

use std::{error, fmt, io};

#[derive(Debug)]
pub enum Error {
    Invalid(String),
    Missing(String),
    NotFound(String),
    Conflict(String),
    Io(io::Error),
    Sqlite { code: i32, message: String },
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Invalid(message)
            | Self::Missing(message)
            | Self::NotFound(message)
            | Self::Conflict(message) => f.write_str(message),
            Self::Io(error) => error.fmt(f),
            Self::Sqlite { code, message } => write!(f, "SQLite ({code}): {message}"),
        }
    }
}

impl error::Error for Error {}

impl From<io::Error> for Error {
    fn from(error: io::Error) -> Self {
        Self::Io(error)
    }
}

pub type Result<T> = std::result::Result<T, Error>;
