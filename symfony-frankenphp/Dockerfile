# Pinned: see "Pinned versions" in README.md. A multi-arch (linux/amd64,
# linux/arm64) tag.
FROM dunglas/frankenphp:1.14.1-php8.5-trixie

# Composer needs unzip (or ext-zip) to extract dist archives; the Debian
# FrankenPHP images ship neither.
RUN apt-get update && apt-get install -y --no-install-recommends unzip && rm -rf /var/lib/apt/lists/*

RUN install-php-extensions pdo_mysql

# The same production php.ini and opcache/JIT settings every other target
# builds with.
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
    } > "$PHP_INI_DIR/conf.d/zz-opcache-tuning.ini"

COPY --from=composer:2 /usr/bin/composer /usr/bin/composer

# prod, debug off. No .env file: composer.json disables dotenv, so these
# and the DB_* variables the harness passes are the whole configuration.
ENV APP_ENV=prod \
    APP_DEBUG=0 \
    APP_SECRET=benchmark-not-a-secret

WORKDIR /app

COPY composer.json composer.lock ./
RUN composer install --no-dev --no-scripts --no-interaction --no-progress --optimize-autoloader

COPY . .
RUN composer dump-autoload --no-dev --optimize --classmap-authoritative \
    && php bin/console cache:warmup

COPY start.sh /start.sh
RUN chmod +x /start.sh

EXPOSE 8080

CMD ["/start.sh"]
