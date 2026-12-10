# kinetis-benchmarks infrastructure (AWS CDK)

Provisions the 3-EC2-instance layout used to run the benchmark suite
with real machine isolation — a dedicated **app** server (runs Docker,
one framework's container at a time), **db** server (MySQL as the
pinned `mysql:8.4.13` image with host networking, not RDS), and **client** server (runs `wrk` and `wrkx`) — so the load generator, the
database, and the framework under test never share CPU/scheduler time
the way running everything on one Docker host does.

The deployment and sweep scripts live in `scripts/`; the top-level
README's "Running it on AWS" section covers them end to end. In brief:

- `scripts/setup-client.sh` installs `wrk` (closed-loop sweep, RPS)
  and builds [`wrkx`](https://github.com/devhands-io/wrkx) natively at
  pinned commit `bec57539360771bedc2fc63a48e3746f1b7a9975`. wrkx is the
  constant-rate, coordinated-omission-corrected generator for the ramp
  phase. The build needs an x86_64 client (as provisioned). Re-runs skip
  it when `/usr/local/share/wrkx/REF` already records that commit. Run
  via `deploy-and-setup.sh`, which allows it 10 minutes.
- `scripts/run-aws-sweep.sh` runs the closed-loop sweep (`DURATION=30`,
  `WARMUP_DURATION=10` by default) and then the wrkx ramp
  (`RAMP`, `RAMP_TESTS`, `RAMP_STAGES`, `RAMP_REPEATS`,
  `RAMP_STAGE_DURATION`) per target. It writes `results.csv`,
  `ramp.csv`, `ramp-summary.csv` and `results.md` under
  `results/<timestamp>-aws/`. Around every measured run, it samples
  `kb-active`'s CPU/memory with `docker stats` on the app instance via
  SSM. The db instance's MySQL is not sampled. By default it runs the 5
  default targets (kinetis-amphp, laravel-octane-frankenphp,
  symfony-frankenphp, hyperf-swoole, spiral-roadrunner), the same set and order as
  `DEFAULT_TARGETS` in `run.sh`. Expect about 1.5 hours per target, so
  pick a subset with `TARGETS="kinetis-frankenphp gin axum"` or skip the
  ramp with `RAMP=0`.
- `scripts/setup-db.sh` runs MySQL as the `mysql:8.4.13` image (the same
  image and server flags as the local `docker-compose.yml`), and
  `scripts/setup-app.sh` builds every `kb-<name>` image in its `IMAGES`
  list, the 5 default targets included.
- `scripts/run-selective.sh` (ad-hoc closed-loop points) uses the same
  `DURATION=30` / `WARMUP_DURATION=10` defaults.

## One-time setup

```sh
npm install

# Only needed once per AWS account+region — creates the S3 bucket/IAM
# roles CDK itself uses to publish deployment assets.
npx cdk bootstrap
```

## Deploy

```sh
npx cdk deploy
```

Outputs the three instances' IDs and private IPs — used to target them
via `aws ssm send-command` for the actual deployment/test steps (git
clone, `docker compose build`, running the sweep).

`cdk.context.json` is committed, not gitignored — it pins the exact
default-VPC/subnet IDs this stack resolved to, so every future deploy
targets the same network layout instead of re-resolving (and
potentially drifting) each time.

## Destroy

```sh
npx cdk destroy
```

Removes exactly what this stack created — the 3 instances, their
security groups, and the shared IAM role/instance profile. The default
VPC itself is only ever looked up, never modified, so it's untouched.

## What's deliberately not in this stack

- **No key pair, no inbound SSH anywhere** — every instance is managed
  exclusively via SSM Session Manager, matching how every other AWS
  interaction in this project has worked. The IAM role attached to all
  three instances carries only `AmazonSSMManagedInstanceCore`.
- **No RDS** — the db instance runs MySQL itself (the pinned
  `mysql:8.4.13` image with host networking, so no NAT or proxy hop),
  matching TechEmpower's own real practice of a dedicated database box
  rather than a managed service with an extra network hop.
- **No load balancer, no auto-scaling** — this is a fixed, three-node
  benchmark rig, not a production service.
