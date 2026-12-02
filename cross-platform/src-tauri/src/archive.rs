//! Native shell coverage for the shared workspace ZIP reader and writer.
use atlas_core::{
    archive::{export_studio_zip, extract},
    sqlite::Connection,
    store::Store,
};
use std::{fs, path::PathBuf};

mod tests {
    use super::*;

    struct Scratch(PathBuf);
    impl Drop for Scratch {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn database_and_assets_survive_archive_round_trip() {
        let root =
            Scratch(std::env::temp_dir().join(format!("atlas-archive-{}", std::process::id())));
        fs::create_dir(&root.0).unwrap();
        let workspace = root.0.join("workspace");
        fs::create_dir_all(workspace.join("assets/f0")).unwrap();
        fs::write(workspace.join("assets/f0/图.png"), b"asset").unwrap();
        let db = Connection::open(&workspace.join("workspace.sqlite"), true).unwrap();
        db.batch(include_str!(
            "../../../LivingAtlasMac/Sources/AtlasCore/Resources/schema.sql"
        ))
        .unwrap();
        db.batch("INSERT INTO workspace(id,title,created_at,updated_at) VALUES('import','Studio','x','x');
            INSERT INTO canvas_view(id,title) VALUES ('atlas','Review');").unwrap();
        let store = Store::open(&workspace).unwrap();
        let archive = root.0.join("project.zip");
        export_studio_zip(&store, &archive).unwrap();
        let extracted = root.0.join("extracted");
        fs::create_dir(&extracted).unwrap();
        extract(&archive, &extracted).unwrap();
        assert_eq!(
            fs::read(extracted.join("assets/f0/图.png")).unwrap(),
            b"asset"
        );
        let reopened = Store::open(&extracted).unwrap();
        assert_eq!(reopened.info().unwrap()["workspace"]["id"].text(), "import");
        assert_eq!(reopened.canvases().unwrap()[0]["id"].text(), "atlas");
        let mut corrupt = fs::read(&archive).unwrap();
        let first_payload = 30 + "workspace.sqlite".len();
        corrupt[first_payload] ^= 1;
        fs::write(&archive, corrupt).unwrap();
        let rejected = root.0.join("rejected");
        fs::create_dir(&rejected).unwrap();
        assert!(extract(&archive, &rejected).is_err());
    }
}
