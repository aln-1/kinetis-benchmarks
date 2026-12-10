# gin: pinned versions

Gin with GORM, the micro-framework Go target. It shares its Go foundation with
`laravel-go/`, so the two differ only in what each framework adds.

| Component | Version | Notes |
| --- | --- | --- |
| Go toolchain | 1.27.5 | Latest Go release (2026-12-04). Laravel Go v0.3.0 needs Go 1.27+. Same as `laravel-go/`. |
| Gin | `github.com/gin-gonic/gin` v1.12.0 | Latest release. Release mode, no logger middleware, `gin.Recovery()` only. |
| GORM | `gorm.io/gorm` v1.31.2 | Latest release. `PrepareStmt: true`, `SkipDefaultTransaction: true`, logger at `Silent`. |
| GORM MySQL dialector | `gorm.io/driver/mysql` v1.6.0 | Latest release. |
| MySQL driver | `github.com/go-sql-driver/mysql` v1.10.1 | Held at Laravel Go v0.3.0's version. v1.11.0 is the latest upstream. |
| Build image | `golang:1.27.5-alpine3.25` | Same as `laravel-go/`. Pinned by tag. |
| Runtime image | `alpine:3.25.0` | Same as `laravel-go/`. Pinned by tag. |

JSON uses `encoding/json` (Gin's default codec without the `sonic`, `go_json`,
or `jsoniter` build tags). Fortunes render through Gin's `html/template`
renderer.

## Shared foundation with laravel-go

Every module compiled into both binaries (`go version -m`) is at the same
version: the eight starred below. gin raises its own older requirements to
Laravel Go's for those and for the other modules both graphs share:

| Module | gin and laravel-go | Gin/GORM's own requirement |
| --- | --- | --- |
| `github.com/go-sql-driver/mysql` * | v1.10.1 | v1.8.1 (`gorm.io/driver/mysql`) |
| `filippo.io/edwards25519` * | v1.2.0 | v1.1.0 |
| `golang.org/x/crypto` * | v0.59.0 | v0.48.0 |
| `golang.org/x/net` * | v0.62.0 | v0.51.0 |
| `golang.org/x/sys` * | v0.50.0 | v0.41.0 |
| `golang.org/x/text` * | v0.44.0 | v0.34.0 |
| `google.golang.org/protobuf` * | v1.36.12 | v1.36.10 |
| `github.com/gabriel-vasile/mimetype` * | v1.4.16 | v1.4.12 |
| `github.com/mattn/go-isatty` | v0.0.24 | v0.0.20 |
| `github.com/klauspost/cpuid/v2` | v2.4.0 | v2.3.0 |
| `github.com/stretchr/testify` | v1.12.1 | v1.11.1 |

\* Compiled into both binaries. Two modules appear in both module graphs only
as test-time dependencies of other modules, are never compiled into either
binary, and differ: `github.com/golang/protobuf` (v1.5.0 here, v1.5.4 in
laravel-go) and `github.com/rogpeppe/go-internal` (v1.10.0 here, v1.14.1).

Both targets configure go-sql-driver the same way, with the session settings of
Laravel Go's `go.laravel.com/db/mysql`: `parseTime=true`, `loc=UTC`,
`time_zone='+00:00'`, `clientFoundRows=true`, and a 10s dial timeout. Both pools
cap open and idle connections at `DB_POOL_SIZE` with a 5-minute idle timeout,
as Laravel Go's `db.Config.Apply` does.

## How the versions were resolved

Versions come from `proxy.golang.org` (`@latest`, `@v/list`, and each
module's `.mod`). The `go.sum` hashes come from `sum.golang.org`. `go.mod` and
`go.sum` are as `go mod tidy` leaves them with Go 1.27.5.
