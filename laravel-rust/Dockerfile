# Same builder and runtime images as axum/Dockerfile. Builds natively on arm64 and amd64.
FROM rust:1.100.1-slim-trixie AS build
WORKDIR /src
COPY . .
RUN --mount=type=cache,target=/usr/local/cargo/registry,sharing=locked \
    --mount=type=cache,target=/src/target,sharing=locked \
    cargo build --release --locked \
    && cp target/release/laravel-rust-bench /usr/local/bin/app

FROM debian:trixie-slim
RUN useradd --system --no-create-home --uid 10001 app
# The deployment guide's layout: the binary runs from the application directory, next to the
# views it reads at runtime (resources/views).
WORKDIR /app
COPY --from=build /usr/local/bin/app /app/app
COPY resources/views /app/resources/views
COPY --chmod=0755 docker-entrypoint.sh /app/docker-entrypoint.sh
# The deployment guide's production settings. Logging is off for the benchmark.
ENV APP_ENV=production \
    APP_DEBUG=false \
    LOG_LEVEL=off \
    SERVER_HOST=0.0.0.0 \
    SERVER_PORT=8080
USER app
EXPOSE 8080
ENTRYPOINT ["/app/docker-entrypoint.sh"]
