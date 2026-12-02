//! Connections and prepared statements own their SQLite handles. Bound text outlives
//! stepping and the statement is finalized before borrowing the connection again.
use crate::{Error, Result, json::Json};
use std::{
    ffi::{CStr, CString, c_char, c_double, c_int, c_uchar, c_void},
    path::Path,
    ptr::{self, NonNull},
    slice,
};

#[repr(C)]
struct Db {
    _opaque: [u8; 0],
}
#[repr(C)]
struct Stmt {
    _opaque: [u8; 0],
}

unsafe extern "C" {
    fn sqlite3_open_v2(
        name: *const c_char,
        db: *mut *mut Db,
        flags: c_int,
        vfs: *const c_char,
    ) -> c_int;
    fn sqlite3_backup_init(
        dest: *mut Db,
        dest_name: *const c_char,
        src: *mut Db,
        src_name: *const c_char,
    ) -> *mut c_void;
    fn sqlite3_backup_step(backup: *mut c_void, pages: c_int) -> c_int;
    fn sqlite3_backup_finish(backup: *mut c_void) -> c_int;
    fn sqlite3_errcode(db: *mut Db) -> c_int;
    fn sqlite3_close(db: *mut Db) -> c_int;
    fn sqlite3_errmsg(db: *mut Db) -> *const c_char;
    fn sqlite3_busy_timeout(db: *mut Db, ms: c_int) -> c_int;
    fn sqlite3_exec(
        db: *mut Db,
        sql: *const c_char,
        callback: *const c_void,
        arg: *mut c_void,
        errmsg: *mut *mut c_char,
    ) -> c_int;
    fn sqlite3_prepare_v2(
        db: *mut Db,
        sql: *const c_char,
        len: c_int,
        stmt: *mut *mut Stmt,
        tail: *mut *const c_char,
    ) -> c_int;
    fn sqlite3_finalize(stmt: *mut Stmt) -> c_int;
    fn sqlite3_step(stmt: *mut Stmt) -> c_int;
    fn sqlite3_bind_parameter_count(stmt: *mut Stmt) -> c_int;
    fn sqlite3_bind_null(stmt: *mut Stmt, index: c_int) -> c_int;
    fn sqlite3_bind_int64(stmt: *mut Stmt, index: c_int, value: i64) -> c_int;
    fn sqlite3_bind_double(stmt: *mut Stmt, index: c_int, value: c_double) -> c_int;
    fn sqlite3_bind_text(
        stmt: *mut Stmt,
        index: c_int,
        value: *const c_char,
        len: c_int,
        destructor: Option<unsafe extern "C" fn(*mut c_void)>,
    ) -> c_int;
    fn sqlite3_column_count(stmt: *mut Stmt) -> c_int;
    fn sqlite3_column_name(stmt: *mut Stmt, col: c_int) -> *const c_char;
    fn sqlite3_column_type(stmt: *mut Stmt, col: c_int) -> c_int;
    fn sqlite3_column_int64(stmt: *mut Stmt, col: c_int) -> i64;
    fn sqlite3_column_double(stmt: *mut Stmt, col: c_int) -> c_double;
    fn sqlite3_column_text(stmt: *mut Stmt, col: c_int) -> *const c_uchar;
    fn sqlite3_column_bytes(stmt: *mut Stmt, col: c_int) -> c_int;
}

pub struct Connection(NonNull<Db>);
struct Statement(NonNull<Stmt>);
const ROW: i32 = 100;
const DONE: i32 = 101;

impl Drop for Connection {
    fn drop(&mut self) {
        unsafe {
            sqlite3_close(self.0.as_ptr());
        }
    }
}
impl Drop for Statement {
    fn drop(&mut self) {
        unsafe {
            sqlite3_finalize(self.0.as_ptr());
        }
    }
}

impl Connection {
    pub fn open(path: &Path, create: bool) -> Result<Self> {
        Self::open_with_flags(path, 2 | if create { 4 } else { 0 })
    }

    pub fn open_read_only(path: &Path) -> Result<Self> {
        Self::open_with_flags(path, 1)
    }

    fn open_with_flags(path: &Path, flags: c_int) -> Result<Self> {
        let path = path
            .to_str()
            .ok_or_else(|| Error::Invalid("SQLite path must be UTF-8".into()))?;
        // Windows Rust canonicalize yields verbatim paths, which SQLite accepts through its UTF-8 Win32 VFS.
        let path = cstring(path)?;
        let mut db = ptr::null_mut();
        let code = unsafe { sqlite3_open_v2(path.as_ptr(), &mut db, flags, ptr::null()) };
        let conn = Self(NonNull::new(db).ok_or_else(|| Error::Sqlite {
            code,
            message: "Unable to allocate SQLite connection".into(),
        })?);
        conn.check(code)?;
        conn.check(unsafe { sqlite3_busy_timeout(conn.0.as_ptr(), 5000) })?;
        conn.batch(
            "PRAGMA foreign_keys=ON; PRAGMA recursive_triggers=ON; PRAGMA synchronous=FULL;",
        )?;
        Ok(conn)
    }

    fn check(&self, code: i32) -> Result<()> {
        if code == 0 {
            return Ok(());
        }
        let message = unsafe { CStr::from_ptr(sqlite3_errmsg(self.0.as_ptr())) }
            .to_string_lossy()
            .into_owned();
        Err(Error::Sqlite { code, message })
    }

    /// Replace the main database in one SQLite transaction, including WAL-mode destinations.
    pub fn restore_from(&self, source: &Connection) -> Result<()> {
        unsafe {
            let backup = sqlite3_backup_init(
                self.0.as_ptr(),
                c"main".as_ptr(),
                source.0.as_ptr(),
                c"main".as_ptr(),
            );
            if backup.is_null() {
                return self.check(sqlite3_errcode(self.0.as_ptr()));
            }
            let result = sqlite3_backup_step(backup, -1);
            let finished = sqlite3_backup_finish(backup);
            if result != DONE {
                self.check(result)?;
            }
            self.check(finished)
        }
    }

    pub fn batch(&self, sql: &str) -> Result<()> {
        let sql = cstring(sql)?;
        self.check(unsafe {
            sqlite3_exec(
                self.0.as_ptr(),
                sql.as_ptr(),
                ptr::null(),
                ptr::null_mut(),
                ptr::null_mut(),
            )
        })
    }

    pub fn query(&self, sql: &str, args: &[Json]) -> Result<Vec<Json>> {
        let sql = cstring(sql)?;
        let mut raw = ptr::null_mut();
        self.check(unsafe {
            sqlite3_prepare_v2(self.0.as_ptr(), sql.as_ptr(), -1, &mut raw, ptr::null_mut())
        })?;
        let statement = Statement(
            NonNull::new(raw).ok_or_else(|| Error::Invalid("Empty SQL statement".into()))?,
        );
        let stmt = statement.0.as_ptr();
        if unsafe { sqlite3_bind_parameter_count(stmt) } as usize != args.len() {
            return Err(Error::Invalid("Incorrect SQLite parameter count".into()));
        }
        for (i, value) in args.iter().enumerate() {
            let index = i as c_int + 1;
            let code = unsafe {
                match value {
                    Json::Null => sqlite3_bind_null(stmt, index),
                    Json::Bool(b) => sqlite3_bind_int64(stmt, index, i64::from(*b)),
                    Json::Number(n) => match n.parse::<i64>() {
                        Ok(v) => sqlite3_bind_int64(stmt, index, v),
                        Err(_) => sqlite3_bind_double(
                            stmt,
                            index,
                            value
                                .f64()
                                .ok_or_else(|| Error::Invalid("Invalid SQLite number".into()))?,
                        ),
                    },
                    Json::String(s) => sqlite3_bind_text(
                        stmt,
                        index,
                        s.as_ptr().cast(),
                        s.len()
                            .try_into()
                            .map_err(|_| Error::Invalid("SQLite text too long".into()))?,
                        None,
                    ),
                    _ => return Err(Error::Invalid("Bind JSON values as text".into())),
                }
            };
            self.check(code)?;
        }
        let names: Vec<_> = (0..unsafe { sqlite3_column_count(stmt) })
            .map(|i| unsafe {
                CStr::from_ptr(sqlite3_column_name(stmt, i))
                    .to_string_lossy()
                    .into_owned()
            })
            .collect();
        let mut rows = Vec::new();
        loop {
            match unsafe { sqlite3_step(stmt) } {
                DONE => return Ok(rows),
                ROW => {
                    let mut row = std::collections::BTreeMap::new();
                    for (i, name) in names.iter().enumerate() {
                        let i = i as c_int;
                        let value = unsafe {
                            match sqlite3_column_type(stmt, i) {
                                1 => sqlite3_column_int64(stmt, i).into(),
                                2 => sqlite3_column_double(stmt, i).into(),
                                3 => {
                                    let bytes = sqlite3_column_text(stmt, i);
                                    let len = sqlite3_column_bytes(stmt, i) as usize;
                                    if bytes.is_null() {
                                        return Err(Error::Invalid(
                                            "SQLite could not read text".into(),
                                        ));
                                    }
                                    let s = std::str::from_utf8(slice::from_raw_parts(bytes, len))
                                        .map_err(|_| {
                                            Error::Invalid("Invalid UTF-8 in SQLite text".into())
                                        })?;
                                    s.into()
                                }
                                5 => Json::Null,
                                _ => {
                                    return Err(Error::Invalid("BLOB is not a JSON column".into()));
                                }
                            }
                        };
                        row.insert(name.clone(), value);
                    }
                    rows.push(Json::Object(row));
                }
                code => self.check(code)?,
            }
        }
    }

    pub fn one(&self, sql: &str, args: &[Json]) -> Result<Option<Json>> {
        Ok(self.query(sql, args)?.into_iter().next())
    }

    pub fn transaction<T>(
        &self,
        write: bool,
        action: impl FnOnce(&Self) -> Result<T>,
    ) -> Result<T> {
        self.batch(if write { "BEGIN IMMEDIATE" } else { "BEGIN" })?;
        struct Rollback<'a>(&'a Connection, bool);
        impl Drop for Rollback<'_> {
            fn drop(&mut self) {
                if self.1 {
                    let _ = self.0.batch("ROLLBACK");
                }
            }
        }
        let mut guard = Rollback(self, true);
        let result = action(self)?;
        self.batch("COMMIT")?;
        guard.1 = false;
        Ok(result)
    }
}

fn cstring(s: &str) -> Result<CString> {
    CString::new(s).map_err(|_| Error::Invalid("NUL in SQLite path or SQL".into()))
}
