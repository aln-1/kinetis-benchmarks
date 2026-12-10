# PHP 8.5.13, the release the FrankenPHP targets run, on the official CLI
# image: Swoole is its own server, running under the CLI SAPI. A
# multi-arch (linux/amd64, linux/arm64) tag. Pinned: see hyperf-swoole/VERSIONS.md.
FROM php:8.5.13-cli-trixie

# Swoole, built from its release tag with its default configure options
# (which need OpenSSL's headers); pdo_mysql for hyperf/database, pcntl for
# Hyperf's annotation scanner (it scans in a forked child). Composer needs
# unzip (or ext-zip) to extract dist archives; the image ships neither.
ARG SWOOLE_VERSION=6.3.1
RUN apt-get update && apt-get install -y --no-install-recommends unzip libssl-dev && rm -rf /var/lib/apt/lists/* \
    && docker-php-ext-install -j"$(nproc)" pdo_mysql pcntl \
    && mkdir -p /usr/src/swoole \
    && curl -fsSL "https://github.com/swoole/swoole-src/archive/refs/tags/v${SWOOLE_VERSION}.tar.gz" \
        | tar -xz -C /usr/src/swoole --strip-components=1 \
    && cd /usr/src/swoole && phpize && ./configure && make -j"$(nproc)" && make install \
    && docker-php-ext-enable swoole \
    && cd / && rm -rf /usr/src/swoole \
    && php -r 'exit(version_compare(swoole_version(), getenv("SWOOLE_VERSION"), "==") ? 0 : 1);'

# The same production php.ini and opcache/JIT settings every other PHP
# target builds with, except opcache.enable_cli=1: Swoole runs under the
# CLI SAPI, so with enable_cli=0 it would run without opcache or JIT at
# all. Hyperf requires swoole.use_shortname=Off (its own Coroutine/Go
# helpers clash with Swoole's short names).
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
    } > "$PHP_INI_DIR/conf.d/zz-opcache-tuning.ini" \
    && echo "swoole.use_shortname=Off" > "$PHP_INI_DIR/conf.d/zz-swoole.ini"

COPY --from=composer:2 /usr/bin/composer /usr/bin/composer

# Production mode: the annotation scan and the DI proxies are generated
# once below, at build, and the server starts from that cache.
ENV APP_ENV=prod \
    SCAN_CACHEABLE=true

WORKDIR /app

COPY composer.json composer.lock ./
RUN composer install --no-dev --no-scripts --no-interaction --no-progress --optimize-autoloader

COPY . .
RUN composer dump-autoload --no-dev --optimize \
    && php bin/hyperf.php

COPY start.sh /start.sh
RUN chmod +x /start.sh

EXPOSE 8080

CMD ["/start.sh"]
