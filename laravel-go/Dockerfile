# Builds natively on the host's architecture (arm64 or amd64): a static
# binary in the Go image, then only that binary in a small Alpine image.
# The Go toolchain matches gin/Dockerfile; see VERSIONS.md.
FROM golang:1.27.5-alpine3.25 AS build

WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download

COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/app .

FROM alpine:3.25.0

COPY --from=build /out/app /app/app
# Laravel's base path is the working directory when no go.mod is beside it.
WORKDIR /app

# Production configuration from Laravel Go's deployment guide. Views are
# compiled into the binary outside debug mode, and production logs request
# lines at debug, below the default info level, so no access log is written.
ENV APP_ENV=production \
    APP_DEBUG=false \
    SERVER_HOST=0.0.0.0 \
    SERVER_PORT=8080

EXPOSE 8080

ENTRYPOINT ["/app/app"]
