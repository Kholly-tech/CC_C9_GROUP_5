# syntax=docker/dockerfile:1.6
# -----------------------------------------------------------------
# QuickTill — production image
# Multi-stage: build deps in builder, copy only what runs.
# -----------------------------------------------------------------

# ---------- Stage 1: builder ----------
FROM node:20-alpine AS builder

WORKDIR /app

# Copy manifests first for layer caching
COPY app/package.json app/package-lock.json* ./

# Install production deps only
RUN npm ci --omit=dev || npm install --omit=dev

# Copy the rest of the source
COPY app/ ./

# ---------- Stage 2: runtime ----------
FROM node:20-alpine AS runtime

# Non-root user
RUN addgroup -S app && adduser -S app -G app

WORKDIR /app

# Copy installed deps + source from builder
COPY --from=builder --chown=app:app /app /app

# App Service Linux containers listen on 8080 by default
ENV PORT=8080
EXPOSE 8080

# Defensive layer only. Azure App Service does NOT read Docker
# HEALTHCHECK for slot warm-up; it uses WEBSITE_SWAP_WARMUP_PING_PATH
# (configured by P3 in T12). This HEALTHCHECK helps local dev and
# non-App-Service environments.
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD wget -qO- http://localhost:8080/health/live || exit 1

USER app

CMD ["node", "server.js"]