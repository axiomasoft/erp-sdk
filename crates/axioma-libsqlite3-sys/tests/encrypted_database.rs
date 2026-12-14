#![cfg(all(feature = "sqlite3mc", not(feature = "fallback-sqlcipher")))]
#![forbid(unsafe_code)]

use rusqlite::{Connection, OpenFlags};

// Written once with sqlite3mc-src 207.1.0, using the default ChaCha20 profile.
// A passphrase exercises the KDF. The writer recorded its own sqlite3mc_version().
const FIXTURE: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/tests/fixtures/sqlite3mc-2.7.1.db"
);

#[test]
fn sqlite3mc_271_compat() -> rusqlite::Result<()> {
    let db = Connection::open_with_flags(FIXTURE, OpenFlags::SQLITE_OPEN_READ_ONLY)?;
    db.pragma_update(None, "key", "sqlite3mc compatibility fixture")?;

    let reader: String = db.query_one("SELECT sqlite3mc_version()", [], |row| row.get(0))?;
    assert_eq!(reader, "SQLite3 Multiple Ciphers 2.8.0");
    assert_eq!(db.pragma_query_one::<String>(None, "cipher")?, "chacha20");
    assert_eq!(db.pragma_query_one::<String>(None, "kdf_iter")?, "64007");
    assert_eq!(
        db.pragma_query_one::<String>(None, "integrity_check")?,
        "ok"
    );

    let (writer, payload): (String, String) =
        db.query_one("SELECT writer, payload FROM seed", [], |row| {
            Ok((row.get(0)?, row.get(1)?))
        })?;
    assert_eq!(writer, "SQLite3 Multiple Ciphers 2.7.1");
    assert_eq!(payload, "encrypted before upgrade");
    Ok(())
}

#[test]
fn sqlite3mc_271_compat_requires_correct_key() -> rusqlite::Result<()> {
    for key in [None, Some("incorrect fixture passphrase")] {
        let db = Connection::open_with_flags(FIXTURE, OpenFlags::SQLITE_OPEN_READ_ONLY)?;
        if let Some(key) = key {
            db.pragma_update(None, "key", key)?;
        }
        let err = db.prepare("SELECT writer FROM seed").unwrap_err();
        assert_eq!(
            err.sqlite_error().map(|e| e.extended_code),
            Some(libsqlite3_sys::SQLITE_NOTADB)
        );
    }
    Ok(())
}
