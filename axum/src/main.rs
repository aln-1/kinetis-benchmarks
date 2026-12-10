use std::process::ExitCode;

use axum::serve::ListenerExt as _;

// The same allocator, at the same version, as laravel-rust/ (its official starter installs it).
#[global_allocator]
static GLOBAL: mimalloc::MiMalloc = mimalloc::MiMalloc;

fn main() -> ExitCode {
    let cores = app::sizing::app_cores();
    let runtime = match tokio::runtime::Builder::new_multi_thread()
        .worker_threads(cores)
        .enable_all()
        .build()
    {
        Ok(runtime) => runtime,
        Err(error) => {
            eprintln!("failed to start the async runtime: {error}");
            return ExitCode::FAILURE;
        }
    };

    match runtime.block_on(serve(cores)) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("{error}");
            ExitCode::FAILURE
        }
    }
}

async fn serve(cores: usize) -> Result<(), Box<dyn std::error::Error>> {
    let db = app::db::pool(&app::db::Settings::from_env(cores))?;
    let router = app::router(app::AppState::new(db));

    // Laravel Rust's server sets TCP_NODELAY on every accepted connection; axum::serve doesn't by
    // default, and `tap_io` is axum's documented way to set it.
    let listener = tokio::net::TcpListener::bind("0.0.0.0:8080").await?.tap_io(|tcp| {
        let _ = tcp.set_nodelay(true);
    });
    axum::serve(listener, router).await?;

    Ok(())
}
