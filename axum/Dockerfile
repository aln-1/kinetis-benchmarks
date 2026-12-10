# Same builder and runtime images as laravel-rust/Dockerfile. Builds natively on arm64 and amd64.
FROM rust:1.100.1-slim-trixie AS build
WORKDIR /src
COPY . .
RUN --mount=type=cache,target=/usr/local/cargo/registry,sharing=locked \
    --mount=type=cache,target=/src/target,sharing=locked \
    cargo build --release --locked \
    && cp target/release/axum-bench /usr/local/bin/app

FROM debian:trixie-slim
RUN useradd --system --no-create-home --uid 10001 app
COPY --from=build /usr/local/bin/app /usr/local/bin/app
USER app
EXPOSE 8080
CMD ["/usr/local/bin/app"]
