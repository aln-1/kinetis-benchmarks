//! The benchmark contract's sizing variables, shared by `main` and the database config section.

use std::num::NonZeroUsize;

/// `APP_CORES`, or the available parallelism when unset or invalid.
pub fn app_cores() -> usize {
    parse_positive(std::env::var("APP_CORES").ok().as_deref()).unwrap_or_else(available_parallelism)
}

/// `DB_POOL_SIZE`, or `cores * 16` when unset or invalid.
pub fn db_pool_size(raw: Option<&str>, cores: usize) -> u32 {
    let size = parse_positive(raw).unwrap_or(cores.saturating_mul(16));
    u32::try_from(size).unwrap_or(u32::MAX)
}

pub fn parse_positive(raw: Option<&str>) -> Option<usize> {
    raw?.trim().parse::<usize>().ok().filter(|&value| value > 0)
}

fn available_parallelism() -> usize {
    std::thread::available_parallelism().map_or(1, NonZeroUsize::get)
}
