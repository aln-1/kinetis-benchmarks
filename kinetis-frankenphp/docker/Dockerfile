# Pinned: see "Pinned versions" in README.md. A multi-arch (linux/amd64,
# linux/arm64) tag. PHP 8.6 (ZTS); the image ships no pecl and no
# mbstring, so ext-event 4.0.2 is built from its PECL tarball with phpize
# and default configure options, and mbstring against oniguruma.
FROM dunglas/frankenphp:1.14.1-php8.6-trixie

RUN apt-get update && apt-get install -y --no-install-recommends unzip && rm -rf /var/lib/apt/lists/*

RUN docker-php-ext-install sockets \
    && apt-get update && apt-get install -y --no-install-recommends libevent-dev libssl-dev libonig-dev pkg-config $PHPIZE_DEPS \
    && curl -fsSLo /tmp/event.tgz https://pecl.php.net/get/event-4.0.2.tgz \
    && echo "7677258f5dc324752b310cd7c3c5f64baf36b49a89708247bfe0a3d3218b0069  /tmp/event.tgz" | sha256sum -c - \
    && mkdir /tmp/event && tar -xzf /tmp/event.tgz -C /tmp/event --strip-components=1 \
    && (cd /tmp/event && phpize && ./configure && make -j"$(nproc)" && make install) \
    && rm -rf /tmp/event /tmp/event.tgz \
    && docker-php-ext-enable --ini-name zzz-event.ini event \
    && docker-php-ext-install mysqli pdo_mysql mbstring \
    && apt-get purge -y --auto-remove $PHPIZE_DEPS \
    && rm -rf /var/lib/apt/lists/*

RUN cp "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini" \
    && { \
        echo "opcache.enable=1"; \
        echo "opcache.enable_cli=0"; \
        echo "opcache.validate_timestamps=0"; \
        echo "opcache.memory_consumption=192"; \
        echo "opcache.interned_strings_buffer=16"; \
        echo "opcache.max_accelerated_files=20000"; \
        echo "opcache.jit=tracing"; \
        echo "opcache.jit_buffer_size=64M"; \
        echo "enable_post_data_reading=0"; \
    } > "$PHP_INI_DIR/conf.d/zz-opcache-tuning.ini"

COPY --from=composer:2 /usr/bin/composer /usr/bin/composer

WORKDIR /app

COPY composer.json composer.lock ./
RUN composer install --no-dev --no-scripts --no-interaction --no-progress --optimize-autoloader

COPY . .
RUN composer dump-autoload --no-dev --optimize

RUN php vendor/bin/kinetis build

# Worker count and per-worker DB pool width are derived from the harness's
# APP_CORES and DB_POOL_SIZE (start.sh).
COPY docker/start.sh /start.sh
RUN chmod +x /start.sh

EXPOSE 8080

CMD ["/start.sh"]
