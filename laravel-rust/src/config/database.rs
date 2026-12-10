use laravel::config::database::{ConnectionConfig, Database};
use laravel::config::{self, Env};

use crate::sizing;

/// The `mysql` connection, built from the benchmark's `DB_*` variables.
///
/// TLS is disabled (`ssl-mode=disabled`), as it is for the axum target and the PHP targets'
/// PDO connections. MySQL 8.4 generates a certificate on first start, so the driver default,
/// `prefer`, would otherwise encrypt this target's database traffic and not the others'.
#[config::section]
fn database(env: &Env) -> Database {
    let mut database = Database::from_env(env);
    database.default = env.get("DB_CONNECTION").unwrap_or_else(|| "mysql".to_owned());

    let cores = sizing::parse_positive(env.get::<String>("APP_CORES").as_deref()).unwrap_or_else(sizing::app_cores);
    let pool = sizing::db_pool_size(env.get::<String>("DB_POOL_SIZE").as_deref(), cores);

    database
        .add_connection("mysql", ConnectionConfig::new(mysql_url(env)).max_connections(pool))
        .apply_env(env);

    database
}

fn mysql_url(env: &Env) -> String {
    let var = |name: &str, default: &str| env.get::<String>(name).unwrap_or_else(|| default.to_owned());

    format!(
        "mysql://{user}:{password}@{host}:{port}/{name}?ssl-mode=disabled",
        user = encode(&var("DB_USER", "tfbench")),
        password = encode(&var("DB_PASSWORD", "tfbench")),
        host = var("DB_HOST", "127.0.0.1"),
        port = var("DB_PORT", "3306"),
        name = encode(&var("DB_NAME", "tfbench")),
    )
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
