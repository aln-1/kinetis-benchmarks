# laravel-go: pinned versions

Laravel Go (`go.laravel.com`, source at github.com/laravel/go-framework). It
shares its Go foundation with `gin/`, so the two differ only in what each
framework adds.

| Component | Version | Notes |
| --- | --- | --- |
| Go toolchain | 1.27.5 | Latest Go release (2026-12-04). Laravel Go's `go.mod` says `go 1.27`. Same as `gin/`. |
| Laravel Go | `go.laravel.com` v0.3.0 | Latest release (2026-12-08, commit `dd3169b0f6b7`). The beta launched as v0.1.0 on 2026-12-02. |
| Application skeleton | github.com/laravel/go v0.3.0 | The layout (`main.go`, `bootstrap/`, `routes/`, `models/`, `resources/views`) and the `go.mod` requirements follow it. |
| ORM | `go.laravel.com/model` (v0.3.0) | Laravel Go's built-in ORM, on its `go.laravel.com/db` query builder. |
| MySQL driver | `go.laravel.com/db/mysql` (v0.3.0) on `github.com/go-sql-driver/mysql` v1.10.1 | The version Laravel Go v0.3.0 requires. |
| Build image | `golang:1.27.5-alpine3.25` | Same as `gin/`. Pinned by tag. |
| Runtime image | `alpine:3.25.0` | Same as `gin/`. Pinned by tag. |

Production setup: `APP_ENV=production` and `APP_DEBUG=false`. Views are compiled
into the binary and parsed once at startup. Request log lines are written at
`debug`, below the default `info` level, so there is no access log. Tracing
stays off because no OTLP endpoint is set. The endpoints are bare routes (no
session, cookies, or CSRF) and keep Laravel's global middleware. `TrustHosts`
is replaced with one that trusts every host, because the harness calls the
container by service name and by `localhost`. JSON uses `web.JSON`
(`encoding/json`), and fortunes render through `web.View` (`html/template`).

## Shared foundation with gin

`gin/` uses the same Go toolchain, build image, and runtime image. Every module
compiled into both binaries (`go version -m`) is at the same version, below
(gin raised its own older requirements to match), as is go-isatty, which both
graphs share:

| Module | Version in both |
| --- | --- |
| `github.com/go-sql-driver/mysql` | v1.10.1 |
| `filippo.io/edwards25519` | v1.2.0 |
| `golang.org/x/crypto` | v0.59.0 |
| `golang.org/x/net` | v0.62.0 |
| `golang.org/x/sys` | v0.50.0 |
| `golang.org/x/text` | v0.44.0 |
| `google.golang.org/protobuf` | v1.36.12 |
| `github.com/gabriel-vasile/mimetype` | v1.4.16 |
| `github.com/mattn/go-isatty` | v0.0.24 |

Two modules appear in both module graphs only as test-time dependencies of
other modules, are never compiled into either binary, and differ:
`github.com/golang/protobuf` (v1.5.4 here, v1.5.0 in gin) and
`github.com/rogpeppe/go-internal` (v1.14.1 here, v1.10.0 in gin).

Both targets open MySQL with go-sql-driver's settings from
`go.laravel.com/db/mysql` (`parseTime=true`, `loc=UTC`, `time_zone='+00:00'`,
`clientFoundRows=true`, 10s dial timeout). Both pools cap open and idle
connections at `DB_POOL_SIZE` with a 5-minute idle timeout.

## How the versions were resolved

Versions come from `proxy.golang.org`, and the `go.sum` hashes from
`sum.golang.org`. `go.mod` is the v0.3.0 skeleton's, with the PostgreSQL driver's
modules (`github.com/jackc/*`) replaced by the MySQL driver's
(`github.com/go-sql-driver/mysql`, `filippo.io/edwards25519`). `go.mod` and
`go.sum` are as `go mod tidy` leaves them with Go 1.27.5.
