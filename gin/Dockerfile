# Builds natively on the host's architecture (arm64 or amd64): a static
# binary in the Go image, then only that binary in a small Alpine image.
# The Go toolchain matches laravel-go/Dockerfile; see VERSIONS.md.
FROM golang:1.27.5-alpine3.25 AS build

WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download

COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/app .

FROM alpine:3.25.0

COPY --from=build /out/app /app/app
WORKDIR /app

ENV GIN_MODE=release

EXPOSE 8080

ENTRYPOINT ["/app/app"]
