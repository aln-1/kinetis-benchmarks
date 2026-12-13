# Official multi-arch image (amd64 and arm64v8 among others), Node.js 26
# LTS, pinned by tag and digest. Every dependency is pure JavaScript, so no
# compiler is needed.

# Compiles the TypeScript. Holds the dev dependencies and the tests too:
#   docker build --target build -t kb-nestjs-build nestjs
#   docker run --rm kb-nestjs-build npm test
FROM node:26.15.0-trixie-slim@sha256:d1bc497dd8ceb2b022365a924f667bca16d1cfe64079911ede70f426a8346818 AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --ignore-scripts --no-audit --no-fund
COPY tsconfig.json tsconfig.build.json ./
COPY src ./src
COPY views ./views
RUN npm run build
COPY test ./test

FROM node:26.15.0-trixie-slim@sha256:d1bc497dd8ceb2b022365a924f667bca16d1cfe64079911ede70f426a8346818

LABEL org.opencontainers.image.title="nestjs" \
      org.opencontainers.image.description="NestJS on the Fastify platform adapter, Node.js cluster workers with mysql2 pools"

WORKDIR /app
ENV NODE_ENV=production

# Production dependencies only, exactly as locked.
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts --no-audit --no-fund

COPY --from=build /app/dist ./dist
COPY views ./views

USER node
EXPOSE 8080

CMD ["node", "dist/src/main.js"]
