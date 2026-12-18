# Geofence / intelligence database: Postgres 15 (same major version and Alpine/musl base as the old
# postgres:15-alpine image, so the existing data directory is used as is) with PostGIS and pgvector.
FROM postgis/postgis:15-3.5-alpine

ARG PGVECTOR_VERSION=v0.8.1
# with_llvm=no: skip JIT bitcode (needs the exact clang the server was built with); OPTFLAGS="": portable binary.
RUN apk add --no-cache --virtual .build-deps git build-base \
 && git clone --depth 1 --branch "$PGVECTOR_VERSION" https://github.com/pgvector/pgvector.git /tmp/pgvector \
 && cd /tmp/pgvector \
 && make with_llvm=no OPTFLAGS="" \
 && make with_llvm=no install \
 && cd / && rm -rf /tmp/pgvector \
 && apk del .build-deps

# A brand-new database gets the extensions at first start; an existing one gets them from the app (CREATE
# EXTENSION IF NOT EXISTS at startup).
COPY 20-extensions.sql /docker-entrypoint-initdb.d/20-extensions.sql
