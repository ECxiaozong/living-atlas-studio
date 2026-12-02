param(
    [Parameter(Mandatory = $true)][string] $SqliteSource,
    [switch] $CliOnly
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$source = (Resolve-Path $SqliteSource).Path
if ((Split-Path -Leaf $source) -ne 'sqlite3.c') {
    throw 'Pass the path to sqlite3.c from the official SQLite amalgamation.'
}
function Check-Exit {
    if ($LASTEXITCODE -ne 0) { throw "Build command failed with exit code $LASTEXITCODE." }
}
Push-Location $root
try {
    $nativeDir = Join-Path $root 'native\windows-x64'
    New-Item -ItemType Directory -Path $nativeDir -Force | Out-Null
    & cl.exe /nologo /O2 /MD /c /DSQLITE_THREADSAFE=1 /DSQLITE_ENABLE_FTS5 /DSQLITE_ENABLE_RTREE /DSQLITE_OMIT_LOAD_EXTENSION "/Fo$nativeDir\sqlite3.obj" $source
    Check-Exit
    & lib.exe /nologo "/OUT:$nativeDir\sqlite3.lib" "$nativeDir\sqlite3.obj"
    Check-Exit
    $env:ATLAS_SQLITE_LIB_DIR = $nativeDir
    $env:ATLAS_SQLITE_LINK_KIND = 'static'
    & cargo test --locked --offline --target x86_64-pc-windows-msvc
    Check-Exit
    & cargo build --locked --offline --release -p atlas-cli --target x86_64-pc-windows-msvc
    Check-Exit
    Copy-Item 'target\x86_64-pc-windows-msvc\release\atlas-rs.exe' "$nativeDir\atlas.exe" -Force
    & "$nativeDir\atlas.exe" --version
    Check-Exit
    if (!$CliOnly) {
        & cargo tauri build --target x86_64-pc-windows-msvc --bundles msi,nsis
        Check-Exit
    }
} finally {
    Pop-Location
    Remove-Item Env:ATLAS_SQLITE_LIB_DIR -ErrorAction SilentlyContinue
    Remove-Item Env:ATLAS_SQLITE_LINK_KIND -ErrorAction SilentlyContinue
}
