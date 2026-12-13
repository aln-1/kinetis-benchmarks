#!/bin/sh
set -e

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

cd /home/ubuntu/kinetis-benchmarks

# Every kb-<name> image run-aws-sweep.sh / run-selective.sh can start, one
# per line: "<name> <build context> [<Dockerfile>]", paths relative to the
# repo root, the Dockerfile defaulting to <context>/Dockerfile. Registering
# a target is one line here. All build in parallel. When TARGETS is set
# (space-separated names), only those images are built.
IMAGES="
kinetis-frankenphp kinetis-frankenphp kinetis-frankenphp/docker/Dockerfile
kinetis-amphp . kinetis-amphp/Dockerfile
laravel-octane-frankenphp . laravel-octane-frankenphp/Dockerfile
symfony-frankenphp symfony-frankenphp
hyperf-swoole hyperf-swoole
spiral-roadrunner spiral-roadrunner
gin gin
axum axum
fastapi fastapi
nestjs nestjs
kinetis-fpm . kinetis-fpm/Dockerfile
kinetis-roadrunner . kinetis-roadrunner/Dockerfile
laravel-go laravel-go
laravel-rust laravel-rust
laravel laravel
symfony symfony
codeigniter codeigniter
yii2 yii2
cakephp cakephp
slim slim
slim-frankenphp slim-frankenphp
"

while read -r name context dockerfile; do
    [ -n "$name" ] || continue
    if [ -n "${TARGETS:-}" ]; then
        case " $TARGETS " in *" $name "*) ;; *) continue ;; esac
    fi
    sudo docker build -t "kb-${name}" -f "${dockerfile:-${context}/Dockerfile}" "./${context}" > "/tmp/build-${name}.log" 2>&1 &
done <<EOF
$IMAGES
EOF
wait

echo "Build results:"
while read -r name context dockerfile; do
    [ -n "$name" ] || continue
    if [ -n "${TARGETS:-}" ]; then
        case " $TARGETS " in *" $name "*) ;; *) continue ;; esac
    fi
    if sudo docker image inspect "kb-${name}" >/dev/null 2>&1; then
        echo "  ${name}: OK"
    else
        echo "  ${name}: FAILED — see /tmp/build-${name}.log"
    fi
done <<EOF
$IMAGES
EOF
