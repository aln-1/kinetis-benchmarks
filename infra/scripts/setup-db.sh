#!/bin/sh
set -e

# MySQL runs as the same pinned image the local docker-compose.yml uses,
# mysql:8.4.13, with host networking (no NAT/proxy hop on port 3306) and the
# same server flags. Ubuntu 24.04's own mysql-server package is MySQL 8.0,
# so a native install could not match it. Idempotent: an existing container
# keeps its data volume; seed.sql only creates and fills what is missing.
MYSQL_IMAGE=mysql:8.4.13
CONTAINER=kb-mysql

if ! command -v git >/dev/null 2>&1; then
    sudo apt-get update -y
    sudo apt-get install -y git
fi

if ! command -v docker >/dev/null 2>&1; then
    curl -fsSL https://get.docker.com | sudo sh
    sudo usermod -aG docker ubuntu
fi

if [ -d /home/ubuntu/kinetis-benchmarks ]; then
    (cd /home/ubuntu/kinetis-benchmarks && sudo -u ubuntu git pull)
else
    sudo -u ubuntu git clone https://github.com/aln-1/kinetis-benchmarks.git /home/ubuntu/kinetis-benchmarks
fi

# An instance set up by an earlier version of this script runs a native
# MySQL on port 3306; stop it so the container can bind the port.
if systemctl is-enabled mysql >/dev/null 2>&1 || systemctl is-active mysql >/dev/null 2>&1; then
    sudo systemctl disable --now mysql
fi

# Recreate the container whenever it runs another image (e.g. after a pin
# change); the data volume survives.
if [ "$(sudo docker inspect -f '{{.Config.Image}}' "$CONTAINER" 2>/dev/null)" != "$MYSQL_IMAGE" ]; then
    sudo docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
    sudo docker run -d --name "$CONTAINER" --restart unless-stopped --network host \
        -e MYSQL_DATABASE=tfbench -e MYSQL_USER=tfbench -e MYSQL_PASSWORD=tfbench -e MYSQL_ROOT_PASSWORD=root \
        -v kb-mysql-data:/var/lib/mysql \
        "$MYSQL_IMAGE" \
        --max-connections=1000 \
        --max-connect-errors=1000000 \
        --innodb-flush-log-at-trx-commit=2 \
        --skip-log-bin
fi

# TCP ping, not the socket: the image's init phase answers on its socket
# before the real server listens on TCP (see docker-compose.yml).
ready=0
for _ in $(seq 1 90); do
    if sudo docker exec "$CONTAINER" mysqladmin ping -h 127.0.0.1 -uroot -proot >/dev/null 2>&1; then
        ready=1
        break
    fi
    sleep 2
done
if [ "$ready" != 1 ]; then
    echo "MySQL never became ready" >&2
    sudo docker logs --tail 30 "$CONTAINER" >&2
    exit 1
fi

sudo docker exec -i "$CONTAINER" mysql --default-character-set=utf8mb4 -h 127.0.0.1 -uroot -proot tfbench \
    < /home/ubuntu/kinetis-benchmarks/schema/seed.sql

query() {
    sudo docker exec "$CONTAINER" mysql -h 127.0.0.1 -uroot -proot -N -e "$1" 2>/dev/null
}
echo "DB setup complete ($(query 'SELECT VERSION();')). World rows: $(query 'SELECT COUNT(*) FROM tfbench.world;')"
echo "Fortune rows: $(query 'SELECT COUNT(*) FROM tfbench.fortune;')"
