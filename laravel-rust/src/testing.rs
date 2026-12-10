use laravel::Application;
use laravel::foundation::ApplicationBuilder;

/// Create a fresh application for tests. No database connection opens until a query runs.
pub fn create() -> Application {
    configure().create()
}

pub fn configure() -> ApplicationBuilder {
    crate::configure().for_testing(env!("CARGO_MANIFEST_DIR")).with_envs([
        ("APP_ENV", "testing"),
        ("APP_DEBUG", "false"),
        ("LOG_LEVEL", "off"),
    ])
}
