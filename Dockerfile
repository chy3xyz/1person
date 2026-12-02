# --- Build stage: zserver (Zig backend) ---
# Uses backend/zserver/scripts/install-zig.sh to install the exact pinned
# Zig 0.17.1 release. zfinal + zcli are fetched by the Zig package manager
# from the build.zig.zon pins (upstream release assets).
# Links libpq (Postgres client) + sqlite3 from Alpine.

FROM alpine:3.21 AS builder

RUN apk add --no-cache git curl bash build-base postgresql-dev sqlite-dev ca-certificates

# Pinned Zig toolchain from official ziglang.org builds
COPY backend/zserver/scripts/install-zig.sh ./backend/zserver/scripts/install-zig.sh
RUN bash backend/zserver/scripts/install-zig.sh /opt/zig
ENV PATH="/opt/zig:${PATH}"

WORKDIR /src

COPY . .

# Build zserver (ReleaseSafe).
# The Zig package manager downloads zfinal/zcli as plain HTTPS files, and that
# download does not retry and does not upgrade a proxy CONNECT tunnel to TLS
# — so the packages are seeded from GitHub's archive endpoint first
# (hash-checked against build.zig.zon) and the build resolves them from the
# local package cache. zfinal's own `zent` dependency is still a git remote,
# so the prefetch covers that one too.
ARG VERSION=dev
ARG COMMIT=unknown
RUN bash backend/zserver/scripts/prefetch-deps.sh /opt/zig
RUN cd backend/zserver && zig build -Doptimize=ReleaseSafe -Dversion=${VERSION} -Dcommit=${COMMIT}

# --- Runtime stage ---
FROM alpine:3.21

RUN apk add --no-cache ca-certificates tzdata postgresql-libs sqlite-libs

WORKDIR /app

# Runtime layout keeps ./zserver binary + ./zserver/migrations (entrypoint contract).
COPY --from=builder /src/backend/zserver/zig-out/bin/zserver ./zserver
COPY --from=builder /src/backend/zserver/migrations ./zserver/migrations
COPY docker/entrypoint.sh .
RUN sed -i 's/\r$//' entrypoint.sh && chmod +x entrypoint.sh

EXPOSE 8080

ENTRYPOINT ["./entrypoint.sh"]
