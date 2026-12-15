# =============================================================================
# SHE V3 — Admin console (admin-web) production image
# =============================================================================
# Multi-stage build:
#   deps   — install the full dependency tree (dev deps included: Tailwind,
#            TypeScript and the build toolchain are required by `next build`)
#   build  — produce the production bundle in .next/
#   runner — production node_modules only + .next + next.config.ts, non-root
#
# Runtime configuration:
#   PORT              (default 3000) — the HTTP port next start binds
#   PROXY_API_TARGET (default http://she-backend:8080) — the backend origin
#                     the /proxy-api/* rewrites in next.config.ts forward to.
#                     next.config.ts is read at SERVER START, so this can be
#                     supplied per container (docker compose / systemd), not
#                     baked in at build time. `she-backend` resolves via the
#                     host-gateway extra_hosts entry, exactly like EMQX.
#
# Health check: GET /login (200). This proves the server is up; the CSP nonce
# itself is asserted in CI by scripts/csp-nonce-smoke.mjs, not by this probe.
# =============================================================================

FROM node:22-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund

FROM node:22-alpine AS build
WORKDIR /app
ENV NEXT_TELEMETRY_DISABLED=1
COPY --from=deps /app/node_modules ./node_modules
COPY . .
RUN npm run build

FROM node:22-alpine AS runner
WORKDIR /app
ENV NODE_ENV=production \
    NEXT_TELEMETRY_DISABLED=1 \
    PORT=3000
# The image ships the non-root `node` user; npm ci runs as root during the
# layer build, then the server runs unprivileged.
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --no-audit --no-fund && npm cache clean --force
COPY --from=build --chown=node:node /app/.next ./.next
COPY --chown=node:node next.config.ts ./
USER node
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD wget -qO- "http://127.0.0.1:${PORT}/login" >/dev/null || exit 1
CMD ["./node_modules/.bin/next", "start"]
