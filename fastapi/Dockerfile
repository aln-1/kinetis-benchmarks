# Official multi-arch image (amd64 and arm64v8 among others). Every
# Python dependency ships manylinux wheels for both, so no compiler is
# needed and --only-binary enforces that.
FROM python:3.15.3-slim-trixie@sha256:3d798c82cc312c95993cb79b1b22b02c838fc5fa6f43beb5cffe75d067cadc4e

LABEL org.opencontainers.image.title="fastapi" \
      org.opencontainers.image.description="FastAPI (micro framework) on Uvicorn workers with SQLAlchemy async ORM + asyncmy"

WORKDIR /app

COPY requirements.txt ./
RUN pip install --no-cache-dir --disable-pip-version-check --root-user-action=ignore \
        --only-binary=:all: --no-deps -r requirements.txt \
    && pip check

COPY app ./app
COPY start.sh /start.sh
RUN chmod +x /start.sh

EXPOSE 8080

CMD ["/start.sh"]
