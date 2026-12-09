#!/usr/bin/env bash
# -----------------------------------------------------------------
# infra/provision.sh
# Idempotent provisioning of QuickTill Azure infrastructure.
#
# Usage: ./provision.sh [--image-tag <tag>]
#
# What this creates (in order):
#   1. Resource Group
#   2. Azure Container Registry (if not exists)
#   3. App Service Plan (Standard S1 — required for slots)
#   4. Web App (production slot) with Docker image
#   5. Staging deployment slot
#   6. PostgreSQL Flexible Server + database
#   7. Connection string + app settings on web app
#   8. Warm-up configuration on both slots
#
# Safe to re-run: every create is guarded by an existence check.
# -----------------------------------------------------------------
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/params.env"

IMAGE_TAG="${1:-latest}"

log()  { echo "[$(date +%H:%M:%S)] $*"; }
fail() { echo "[ERROR] $*" >&2; exit 1; }

# ---------- Prerequisite checks ----------
command -v az >/dev/null || fail "Azure CLI not installed"
az account show >/dev/null 2>&1 || fail "Not logged in. Run 'az login' first."

# ---------- 1. Resource Group ----------
log "Ensuring resource group: $RESOURCE_GROUP"
if [[ "$(az group exists --name "$RESOURCE_GROUP")" == "true" ]]; then
  log "  Resource group already exists — skipping"
else
  az group create --name "$RESOURCE_GROUP" --location "$LOCATION" --output none
  log "  Created"
fi

# ---------- 2. Container Registry ----------
log "Ensuring container registry: $ACR_NAME"
if az acr show --name "$ACR_NAME" --resource-group "$RESOURCE_GROUP" >/dev/null 2>&1; then
  log "  ACR already exists — skipping"
else
  az acr create \
    --name "$ACR_NAME" \
    --resource-group "$RESOURCE_GROUP" \
    --sku "$ACR_SKU" \
    --admin-enabled true \
    --output none
  log "  Created"
fi

# ---------- 3. App Service Plan ----------
log "Ensuring App Service Plan: $APP_PLAN_NAME"
if az appservice plan show --name "$APP_PLAN_NAME" --resource-group "$RESOURCE_GROUP" >/dev/null 2>&1; then
  log "  Plan already exists — skipping"
else
  az appservice plan create \
    --name "$APP_PLAN_NAME" \
    --resource-group "$RESOURCE_GROUP" \
    --location "$LOCATION" \
    --sku "$APP_PLAN_SKU" \
    --is-linux \
    --output none
  log "  Created (SKU: $APP_PLAN_SKU)"
fi

# ---------- 4. Web App (production slot) ----------
log "Ensuring Web App: $APP_NAME"
if az webapp show --name "$APP_NAME" --resource-group "$RESOURCE_GROUP" >/dev/null 2>&1; then
  log "  Web app already exists — skipping"
else
  az webapp create \
    --name "$APP_NAME" \
    --resource-group "$RESOURCE_GROUP" \
    --plan "$APP_PLAN_NAME" \
    --deployment-container-image-name "${ACR_NAME}.azurecr.io/quicktill:${IMAGE_TAG}" \
    --output none
  log "  Created"
fi

# Configure ACR credentials (admin user)
ACR_PASSWORD=$(az acr credential show --name "$ACR_NAME" --query "passwords[0].value" -o tsv)
az webapp config container set \
  --name "$APP_NAME" \
  --resource-group "$RESOURCE_GROUP" \
  --docker-custom-image-name "${ACR_NAME}.azurecr.io/quicktill:${IMAGE_TAG}" \
  --docker-registry-server-url "https://${ACR_NAME}.azurecr.io" \
  --docker-registry-server-user "$ACR_NAME" \
  --docker-registry-server-password "$ACR_PASSWORD" \
  --output none

# ---------- 5. Staging Slot ----------
log "Ensuring staging slot: $STAGING_SLOT_NAME"
if az webapp deployment slot show --name "$APP_NAME" --resource-group "$RESOURCE_GROUP" --slot "$STAGING_SLOT_NAME" >/dev/null 2>&1; then
  log "  Staging slot already exists — skipping"
else
  az webapp deployment slot create \
    --name "$APP_NAME" \
    --resource-group "$RESOURCE_GROUP" \
    --slot "$STAGING_SLOT_NAME" \
    --configuration-source "$APP_NAME" \
    --output none
  log "  Created"
fi

# ---------- 6. PostgreSQL ----------
log "Ensuring PostgreSQL server: $DB_SERVER_NAME"
if az postgres flexible-server show --name "$DB_SERVER_NAME" --resource-group "$RESOURCE_GROUP" >/dev/null 2>&1; then
  log "  Database server already exists — skipping"
  # Retrieve existing password from app settings
  DATABASE_URL=$(az webapp config appsettings list \
    --name "$APP_NAME" \
    --resource-group "$RESOURCE_GROUP" \
    --query "[?name=='DATABASE_URL'].value" -o tsv)
  if [[ -z "$DATABASE_URL" ]]; then
    fail "Database exists but DATABASE_URL is not set. Manual intervention required."
  fi
else
  DB_PASSWORD=$(openssl rand -base64 24 | tr -d '/+=' | head -c 24)
  az postgres flexible-server create \
    --name "$DB_SERVER_NAME" \
    --resource-group "$RESOURCE_GROUP" \
    --location "$LOCATION" \
    --admin-user "$DB_ADMIN_USER" \
    --admin-password "$DB_PASSWORD" \
    --sku-name "$DB_SKU" \
    --version "$DB_VERSION" \
    --storage-size 32 \
    --public-access 0.0.0.0 \
    --output none

  az postgres flexible-server db create \
    --resource-group "$RESOURCE_GROUP" \
    --server-name "$DB_SERVER_NAME" \
    --database-name "$DB_NAME" \
    --output none

  az postgres flexible-server firewall-rule create \
    --resource-group "$RESOURCE_GROUP" \
    --name "$DB_SERVER_NAME" \
    --rule-name "AllowAzureServices" \
    --start-ip-address 0.0.0.0 \
    --end-ip-address 0.0.0.0 \
    --output none

  DATABASE_URL="postgresql://${DB_ADMIN_USER}:${DB_PASSWORD}@${DB_SERVER_NAME}.postgres.database.azure.com:5432/${DB_NAME}?sslmode=require"
  log "  Database created"
fi

# ---------- 7. App Settings (both slots) ----------
log "Configuring app settings on web app"
az webapp config appsettings set \
  --name "$APP_NAME" \
  --resource-group "$RESOURCE_GROUP" \
  --settings \
    DATABASE_URL="$DATABASE_URL" \
    DB_POOL_MAX="20" \
    DB_POOL_HEALTH_MIN="5" \
    DB_SSL="true" \
    NODE_ENV="production" \
    PORT="8080" \
  --output none

# ---------- 8. Warm-up Configuration ----------
log "Configuring warm-up on both slots"
az webapp config appsettings set \
  --name "$APP_NAME" \
  --resource-group "$RESOURCE_GROUP" \
  --slot "$STAGING_SLOT_NAME" \
  --slot-settings \
    WEBSITE_SWAP_WARMUP_PING_PATH="/health/ready" \
    WEBSITE_SWAP_WARMUP_PING_STATUSES="200" \
  --output none

az webapp config appsettings set \
  --name "$APP_NAME" \
  --resource-group "$RESOURCE_GROUP" \
  --slot-settings \
    WEBSITE_SWAP_WARMUP_PING_PATH="/health/ready" \
    WEBSITE_SWAP_WARMUP_PING_STATUSES="200" \
  --output none

# ---------- Summary ----------
PROD_URL="https://${APP_NAME}.azurewebsites.net"
STAGING_URL="https://${APP_NAME}-${STAGING_SLOT_NAME}.azurewebsites.net"

cat <<EOF

==========================================
 PROVISIONING COMPLETE
==========================================
Resource Group : $RESOURCE_GROUP
App Service    : $APP_NAME (SKU: $APP_PLAN_SKU)
Production URL : $PROD_URL
Staging URL    : $STAGING_URL
Database       : $DB_SERVER_NAME.postgres.database.azure.com
==========================================

Next steps:
  1. Run migration: psql "<connection>" -f app/migrations/001_init.sql
  2. Verify staging health: curl -i $STAGING_URL/health/ready
  3. Hand off URLs to P4 for pipeline configuration.
EOF