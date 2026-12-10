use diesel_async::AsyncMysqlConnection;
use diesel_async::pooled_connection::deadpool::{BuildError, Pool};
use diesel_async::pooled_connection::{AsyncDieselConnectionManager, ManagerConfig, RecyclingMethod};

use crate::sizing;

pub type DbPool = Pool<AsyncMysqlConnection>;

/// The MySQL connection settings from the benchmark's `DB_*` variables.
pub struct Settings {
    pub url: String,
    pub pool_size: usize,
}

impl Settings {
    pub fn from_env(cores: usize) -> Self {
        let var = |name: &str, default: &str| std::env::var(name).unwrap_or_else(|_| default.to_owned());

        // No TLS: mysql_async only negotiates it when SSL options are set, and this URL sets none,
        // just as laravel-rust's `ssl-mode=disabled` builds its options without any.
        // `prefer_socket=false` matches laravel-rust's driver options too.
        let url = format!(
            "mysql://{user}:{password}@{host}:{port}/{name}?prefer_socket=false",
            user = encode(&var("DB_USER", "tfbench")),
            password = encode(&var("DB_PASSWORD", "tfbench")),
            host = var("DB_HOST", "127.0.0.1"),
            port = var("DB_PORT", "3306"),
            name = encode(&var("DB_NAME", "tfbench")),
        );

        Self {
            url,
            pool_size: usize::try_from(sizing::db_pool_size(
                std::env::var("DB_POOL_SIZE").ok().as_deref(),
                cores,
            ))
            .unwrap_or(usize::MAX),
        }
    }
}

/// Build the pool. `DB_POOL_SIZE` caps the open connections, which open on first use.
///
/// `RecyclingMethod::Fast` only checks a returned connection for an unfinished transaction.
/// diesel-async's default, `Verified`, runs `SELECT 1` on every checkout, a round trip per
/// request that laravel-rust's pool doesn't make (it pings only a connection idle for a minute).
pub fn pool(settings: &Settings) -> Result<DbPool, BuildError> {
    let mut config = ManagerConfig::default();
    config.recycling_method = RecyclingMethod::Fast;
    let manager = AsyncDieselConnectionManager::<AsyncMysqlConnection>::new_with_config(&settings.url, config);

    Pool::builder(manager).max_size(settings.pool_size).build()
}

/// Percent-encode everything but RFC 3986's unreserved characters, so any password survives the URL.
fn encode(value: &str) -> String {
    let mut encoded = String::with_capacity(value.len());
    for byte in value.bytes() {
        if byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'.' | b'_' | b'~') {
            encoded.push(char::from(byte));
        } else {
            encoded.push_str(&format!("%{byte:02X}"));
        }
    }
    encoded
}
