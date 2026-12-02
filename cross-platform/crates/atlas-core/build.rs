use std::{env, path::PathBuf};

fn main() {
    println!("cargo:rerun-if-env-changed=ATLAS_SQLITE_LIB_DIR");
    println!("cargo:rerun-if-env-changed=ATLAS_SQLITE_LINK_KIND");
    let target = env::var("CARGO_CFG_TARGET_OS").unwrap();
    if let Some(dir) = env::var_os("ATLAS_SQLITE_LIB_DIR") {
        let dir = PathBuf::from(dir);
        println!("cargo:rustc-link-search=native={}", dir.display());
        let kind = env::var("ATLAS_SQLITE_LINK_KIND").unwrap_or_else(|_| "static".into());
        assert!(matches!(kind.as_str(), "static" | "dylib"));
        println!("cargo:rustc-link-lib={kind}=sqlite3");
        if target == "android" && kind == "static" {
            println!("cargo:rustc-link-lib=m");
        }
    } else {
        match target.as_str() {
            "windows" | "android" => panic!(
                "Build SQLite using scripts/build-windows.ps1 or scripts/build-android.sh, or set ATLAS_SQLITE_LIB_DIR to a SQLite library built for the target"
            ),
            _ => println!("cargo:rustc-link-lib=sqlite3"),
        }
    }
}
