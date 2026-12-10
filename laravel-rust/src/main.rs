use std::process::ExitCode;

// The official starter's allocator. axum/ installs the same mimalloc version, so neither side
// gets an allocator the other doesn't.
#[global_allocator]
static GLOBAL: mimalloc::MiMalloc = mimalloc::MiMalloc;

fn main() -> ExitCode {
    // `Application::run` starts Tokio with `Runtime::new()`, which sizes its worker pool from
    // `TOKIO_WORKER_THREADS`. Translate the benchmark's `APP_CORES` into it before any thread
    // starts, so the starter's `configure().run()` entry point stays as it ships.
    let cores = app::sizing::app_cores();
    // SAFETY: `main` is still single-threaded here: no runtime, logger, or other thread exists yet.
    unsafe { std::env::set_var("TOKIO_WORKER_THREADS", cores.to_string()) };

    app::configure().run()
}
