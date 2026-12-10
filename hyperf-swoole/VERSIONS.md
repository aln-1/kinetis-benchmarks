# hyperf-swoole: pinned versions

Hyperf on Swoole: a minimal Hyperf 3.2 skeleton (`bin/hyperf.php`,
`config/`) with one controller (`app/Controller/BenchmarkController.php`)
behind the Hyperf router (`config/routes.php`). The DB routes use Hyperf's
query builder (`Db::table()`, no models, the same choice as
`laravel-octane-frankenphp`'s `DB::table()`) on hyperf/db-connection's
coroutine connection pool. Fortunes are built as a string with every
message passed through `htmlspecialchars(ENT_QUOTES, 'UTF-8')`, the same
markup as `slim/templates/fortunes.php`. In the default comparison set;
run it alone with `TARGETS="hyperf-swoole:8101" ./run.sh`.

All versions were the latest stable releases on 2026-12-10 (Packagist for
the Hyperf packages, the swoole/swoole-src GitHub releases for Swoole).

| Component | Version | Notes |
|---|---|---|
| Base image | `php:8.5.13-cli-trixie` | official, multi-arch; the same PHP 8.5.13 the FrankenPHP targets run. Pinned by tag. |
| Swoole | 6.3.1 | released 2026-12-07; built from the `v6.3.1` source tag with its default configure options (OpenSSL on). The build fails if `swoole_version()` differs. |
| hyperf/framework | 3.2.0 | |
| hyperf/http-server | 3.2.0 | hyperf/server 3.2.7, hyperf/http-message 3.2.0, nikic/fast-route 1.4.0 |
| hyperf/di | 3.2.2 | |
| hyperf/config | 3.2.0 | |
| hyperf/db-connection | 3.2.0 | hyperf/database 3.2.7, hyperf/pool 3.2.1 |
| hyperf/engine | 2.15.0 | Swoole engine adapter |
| PHP extensions | pdo_mysql, pcntl (bundled with PHP 8.5.13) | pcntl is required by Hyperf's annotation scanner, which scans in a forked child |
| Composer | `composer:2` image | as every other PHP target |

Every other package is locked in `composer.lock`.

## Runtime

- `start.sh` derives the sizing from the harness contract (README, "Sizing
  contract"): `worker_num = APP_CORES` Swoole worker processes (Hyperf's
  own default is `swoole_cpu_num()`, one per CPU). A Swoole worker is an
  event loop that runs every request as a coroutine, so like the Python
  target (one Uvicorn process per core), not the blocking PHP worker
  targets' `ceil(2.5 × APP_CORES)` threads. Swoole's reactor threads are
  also set to `APP_CORES`; left alone, Swoole sizes them from the host's CPU
  count, which ignores the container's `cpus:` limit.
- Each worker has its own hyperf/db-connection pool of `max_connections =
  floor(DB_POOL_SIZE / APP_CORES)` (16 both locally, 32 / 2, and on the
  8-vCPU AWS app instance, 128 / 8), `min_connections = 1`, opened on
  demand. All workers together hold at most `DB_POOL_SIZE` connections.
  A coroutine holds one pooled connection for its whole request. The pool's
  `wait_timeout` is 10s, longer than the harness client's 8s timeout, so a
  saturated pool shows up as latency rather than as 500 responses.
- pdo_mysql becomes non-blocking through Swoole's runtime hooks
  (`SWOOLE_HOOK_FLAGS`, Hyperf's `DefaultOption::hookFlags()`).
- Server mode is the skeleton's `SWOOLE_PROCESS`. The skeleton's
  `max_request` recycling is set to 0 (off), as on every PHP worker target,
  and its HTTP/2 option is dropped.
- Production mode: `APP_ENV=prod`; the annotation scan cache and DI proxies
  are generated at image build (`SCAN_CACHEABLE=true`, `php bin/hyperf.php`),
  so the server starts from them; no file watcher (`hyperf/watcher` is not
  installed); the stdout logger logs warnings and above only.
- `php.ini-production` and the shared opcache/JIT tuning, with
  `opcache.enable_cli=1` because Swoole runs under the CLI SAPI;
  `swoole.use_shortname=Off`, which Hyperf requires.
