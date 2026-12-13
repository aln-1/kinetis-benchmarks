# The same Kinetis application as kinetis-frankenphp/, served by
# kinetis/amphp-adapter (amphp/http-server on the Revolt event loop) instead
# of FrankenPHP. Build context is the repo root: src/, public/ and
# resources/ are copied from kinetis-frankenphp/; only
# composer.json/composer.lock and start.sh live here.
FROM php:8.6.0-nts-trixie

# ext-event is Revolt's epoll backend: the amphp runtime's loop watches
# every client connection, past select()'s 1024 fd ceiling. pcntl lets the
# supervisor fork one process per core. The PHP 8.6 images no longer compile
# mbstring in (kinetis/framework requires it; built here against oniguruma),
# ship no pecl (ext-event 4.0.2 is built from its PECL tarball with phpize
# and default configure options), and build opcache in.
RUN apt-get update && apt-get install -y --no-install-recommends unzip libevent-dev libssl-dev libonig-dev pkg-config \
    && docker-php-ext-install sockets pcntl mysqli pdo_mysql mbstring \
    && curl -fsSLo /tmp/event.tgz https://pecl.php.net/get/event-4.0.2.tgz \
    && echo "7677258f5dc324752b310cd7c3c5f64baf36b49a89708247bfe0a3d3218b0069  /tmp/event.tgz" | sha256sum -c - \
    && mkdir /tmp/event && tar -xzf /tmp/event.tgz -C /tmp/event --strip-components=1 \
    && (cd /tmp/event && phpize && ./configure && make -j"$(nproc)" && make install) \
    && rm -rf /tmp/event /tmp/event.tgz \
    && docker-php-ext-enable --ini-name zzz-event.ini event \
    && rm -rf /var/lib/apt/lists/*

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
        echo "memory_limit=512M"; \
    } > "$PHP_INI_DIR/conf.d/zz-opcache-tuning.ini"

COPY --from=composer:2 /usr/bin/composer /usr/bin/composer

WORKDIR /app

COPY kinetis-amphp/composer.json kinetis-amphp/composer.lock ./
RUN composer install --no-dev --no-scripts --no-interaction --no-progress --optimize-autoloader

COPY kinetis-frankenphp/public ./public
COPY kinetis-frankenphp/src ./src
COPY kinetis-frankenphp/resources ./resources

RUN composer dump-autoload --no-dev --optimize

RUN php vendor/bin/kinetis build

# Process count and per-process DB pool width are derived from the
# harness's APP_CORES and DB_POOL_SIZE (start.sh).
COPY kinetis-amphp/start.sh /start.sh
RUN chmod +x /start.sh

EXPOSE 8080

STOPSIGNAL SIGTERM

CMD ["/start.sh"]
