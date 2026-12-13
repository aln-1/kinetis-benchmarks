# Pinned, the same as spiral-roadrunner: RoadRunner 3.3.2 by tag and
# multi-arch index digest. PHP is 8.6.0 (NTS), unlike spiral-roadrunner.
FROM ghcr.io/roadrunner-server/roadrunner:3.3.2@sha256:2d7d5af0bc7ec1c25db47f18e2ff1c3272d04ed9edfd37514a8815c178389114 AS roadrunner

FROM php:8.6.0-nts-alpine

# ext-sockets is a real, hard require of spiral/roadrunner-worker. It
# compiles fine under Alpine — $PHPIZE_DEPS alone is not enough (a
# missing linux/sock_diag.h), but adding linux-headers closes the gap.
# The PHP 8.6 images build opcache in but no longer compile mbstring in
# (kinetis/framework requires it): oniguruma stays for the runtime, its
# -dev package goes with the build deps.
RUN apk add --no-cache oniguruma \
    && apk add --no-cache $PHPIZE_DEPS linux-headers oniguruma-dev \
    && docker-php-ext-install sockets mysqli pdo_mysql mbstring \
    && apk del $PHPIZE_DEPS linux-headers oniguruma-dev

# Keep Revolt on StreamSelectDriver, its backend here on PHP 8.4: on 8.6
# without uv/ev/event, revolt/event-loop 1.1.0 picks IoPollDriver instead.
# DriverFactory reads REVOLT_DRIVER; RoadRunner workers inherit it.
ENV REVOLT_DRIVER=Revolt\\EventLoop\\Driver\\StreamSelectDriver

RUN cp "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini" \
    && { \
        echo "opcache.enable=1"; \
        echo "opcache.enable_cli=1"; \
        echo "opcache.validate_timestamps=0"; \
        echo "opcache.memory_consumption=192"; \
        echo "opcache.interned_strings_buffer=16"; \
        echo "opcache.max_accelerated_files=20000"; \
        echo "opcache.jit=tracing"; \
        echo "opcache.jit_buffer_size=64M"; \
    } > "$PHP_INI_DIR/conf.d/zz-opcache-tuning.ini"

COPY --from=roadrunner /usr/bin/rr /usr/local/bin/rr
COPY --from=composer:2 /usr/bin/composer /usr/bin/composer

WORKDIR /app

COPY kinetis-roadrunner/composer.json kinetis-roadrunner/composer.lock ./
RUN composer install --no-dev --no-scripts --no-interaction --no-progress --optimize-autoloader

COPY kinetis-frankenphp/public ./public
COPY kinetis-frankenphp/src ./src
COPY kinetis-frankenphp/resources ./resources
COPY kinetis-roadrunner/.rr.yaml ./.rr.yaml
COPY --chmod=755 kinetis-roadrunner/start.sh /app/start.sh

RUN composer dump-autoload --no-dev --optimize

RUN php vendor/bin/kinetis build

EXPOSE 8080

# Worker count and per-worker DB pool are derived from the harness's
# APP_CORES and DB_POOL_SIZE (start.sh).
CMD ["/app/start.sh"]
