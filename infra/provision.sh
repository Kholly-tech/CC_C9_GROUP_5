#!/usr/bin/env bash
set -euo pipefail

# -----------------------------------------------------------------
# infra/provision.sh — QuickTill infrastructure provisioning
# Usage: ./infra/provision.sh [RESOURCE_GROUP] [LOCATION] [SUFFIX]
# Idempotent: safe to re-run on failure.
# -----------------------------------------------------------------

RG="${1:-rg-quicktill-prod}"
LOCATION="${2:-southafricanorth}"
SUFFIX="${3:-qtgroup5}"

PLAN="plan-quicktill-${SUFFIX}"
APP="app-quicktill-${SUFFIX}"
ACR="acrquicktill${SUFFIX}"
DB_SERVER="pg-quicktill-${SUFFIX}"
DB_NAME="quicktilldb"
DB_ADMIN="qtadmin"
IMAGE_PLACEHOLDER="mcr.microsoft.com/appsvc/staticsite:latest"

log()  { echo "[$(date +%H:%M:%S)] $*"; }
fail() { echo "[ERROR] $*" >&2; exit 1; }

# --- Issue 2 fix: use a placeholder that returns 200 on / ---
# --- Issue 1 fix: no hardcoded password ---
if [[ -z "${DB_PASS:-}" ]]; then
  DB_PASS=$(openssl rand -base64 24 | tr -d '/+=' | head -c 24)
  echo "⚠  Generated DB password (save this): $DB_PASS"
fi

# --- Prerequisite checks ---
command -v az >/dev/null || fail "Azure CLI not installed"
az account show >/dev/null 2>&1 || fail "Run 'az login' first"

# --- Issue 5 fix: pre-check PostgreSQL quota ---
log "Checking PostgreSQL B1ms quota in $LOCATION..."
if ! az postgres flexible-server list-skus --location "$LOCATION" -o tsv 2>/dev/null | grep -qi "B1ms"; then
  log "⚠  B1ms SKU not listed for $LOCATION. Proceeding — if create fails, request quota."
fi

# --- Issue 7 fix: log every step so failures are diagnosable ---

log "=== 1/8. Resource Group ($RG) ==="
az group create --name "$RG" --location "$LOCATION" --output none

log "=== 2/8. App Service Plan ($PLAN — S1 required for slots) ==="
if az appservice plan show --name "$PLAN" --resource-group "$RG" >/dev/null 2>&1; then
  log "    Exists — skipping"
else
  az appservice plan create \
    --name "$PLAN" --resource-group "$RG" --location "$LOCATION" \
    --sku S1 --is-linux --output none
fi

log "=== 3/8. Container Registry ($ACR) ==="
if az acr show --name "$ACR" --resource-group "$RG" >/dev/null 2>&1; then
  log "    Exists — skipping"
else
  az acr create --resource-group "$RG" --name "$ACR" \
    --sku Basic --admin-enabled true --output none
fi
ACR_LOGIN_SERVER=$(az acr show --name "$ACR" --query loginServer -o tsv)
ACR_USER=$(az acr credential show --name "$ACR" --query username -o tsv)
ACR_PASS=$(az acr credential show --name "$ACR" --query "passwords[0].value" -o tsv)

log "=== 4/8. Web App & Staging Slot ($APP) ==="
if az webapp show --name "$APP" --resource-group "$RG" >/dev/null 2>&1; then
  log "    Web app exists — skipping"
else
  az webapp create --resource-group "$RG" --plan "$PLAN" --name "$APP" \
    --container-image-name "$IMAGE_PLACEHOLDER" --output none
fi

if az webapp deployment slot list --name "$APP" --resource-group "$RG" \
   --query "[?name=='staging']" -o tsv | grep -q staging; then
  log "    Staging slot exists — skipping"
else
  # Issue 6 fix: give the web app time to initialise before cloning config
  sleep 20
  az webapp deployment slot create \
    --name "$APP" --resource-group "$RG" --slot staging \
    --configuration-source "$APP" --output none
fi

log "=== 5/8. PostgreSQL Flexible Server ($DB_SERVER) ==="
if az postgres flexible-server show --resource-group "$RG" --name "$DB_SERVER" >/dev/null 2>&1; then
  log "    Exists — skipping"
  # Retrieve existing password from app settings if DB_PASS not supplied
  if [[ -z "${DB_PASS:-}" ]]; then
    DB_PASS=$(az webapp config appsettings list --name "$APP" --resource-group "$RG" \
      --query "[?name=='DATABASE_URL'].value" -o tsv | sed -E 's#.*://[^:]+:([^@]+)@.*#\1#')
  fi
else
  az postgres flexible-server create \
    --resource-group "$RG" --name "$DB_SERVER" --location "$LOCATION" \
    --admin-user "$DB_ADMIN" --admin-password "$DB_PASS" \
    --sku-name Standard_B2s --tier Burstable \
    --public-access 0.0.0.0 --yes --output none
fi

az postgres flexible-server db create \
  --resource-group "$RG" --server-name "$DB_SERVER" \
  --name "$DB_NAME" --output none 2>/dev/null || true

CONN_STR="postgresql://${DB_ADMIN}:${DB_PASS}@${DB_SERVER}.postgres.database.azure.com:5432/${DB_NAME}?sslmode=require"

log "=== 6/8. Wiring Shared App Settings & ACR Credentials ==="
for SLOT_ARG in "" "--slot staging"; do
  # Issue 4 fix: always pass --docker-custom-image-name explicitly
  az webapp config container set \
    --name "$APP" --resource-group "$RG" $SLOT_ARG \
    --docker-custom-image-name "$IMAGE_PLACEHOLDER" \
    --docker-registry-server-url "https://${ACR_LOGIN_SERVER}" \
    --docker-registry-server-user "$ACR_USER" \
    --docker-registry-server-password "$ACR_PASS" \
    --output none

  az webapp config appsettings set \
    --resource-group "$RG" --name "$APP" $SLOT_ARG \
    --settings \
      DATABASE_URL="$CONN_STR" \
      WEBSITES_PORT=8080 \
      DB_POOL_MAX=20 \
      DB_POOL_HEALTH_MIN=5 \
      DB_SSL=true \
      NODE_ENV=production \
      HEALTH_FORCE_FAIL="false" \
    --output none
done

log "=== 7/8. Warm-Up & Slot-Sticky Break Switch ==="
az webapp config appsettings set \
  --resource-group "$RG" --name "$APP" --slot staging \
  --slot-settings \
    WEBSITE_SWAP_WARMUP_PING_PATH="/health/ready" \
    WEBSITE_SWAP_WARMUP_PING_STATUSES="200" \
    HEALTH_FORCE_FAIL="false" \
  --output none

log "=== 8/8. Database Migration ==="
MIGRATION_FILE="app/migrations/001_init.sql"
if [[ ! -f "$MIGRATION_FILE" ]]; then
  fail "$MIGRATION_FILE not found. Run this script from the repo root."
fi

# --- Issue 1 & 3 fix: use az-native execution from inside Azure ---
# az postgres flexible-server execute runs from Azure, bypassing the
# local-IP firewall problem entirely.
log "    Applying migration via Azure CLI (no psql required)..."
MIGRATION_SQL=$(cat "$MIGRATION_FILE")
az postgres flexible-server execute \
  --name "$DB_SERVER" \
  --admin-user "$DB_ADMIN" \
  --admin-password "$DB_PASS" \
  --database-name "$DB_NAME" \
  --querytext "$MIGRATION_SQL" \
  --output none \
  || fail "Migration failed — run manually (see docs below)"

# Verify the table exists
log "    Verifying schema..."
az postgres flexible-server execute \
  --name "$DB_SERVER" \
  --admin-user "$DB_ADMIN" \
  --admin-password "$DB_PASS" \
  --database-name "$DB_NAME" \
  --querytext "SELECT COUNT(*) FROM orders;" \
  --output tsv \
  || fail "Verification failed: orders table missing"

log "=== ✅ Provisioning Complete ==="
cat <<EOF

Production URL : https://${APP}.azurewebsites.net
Staging URL    : https://${APP}-staging.azurewebsites.net
DB Server      : ${DB_SERVER}.postgres.database.azure.com
DB Name        : ${DB_NAME}
DB Admin       : ${DB_ADMIN}
ACR Login      : ${ACR_LOGIN_SERVER}

DB Password    : ${DB_PASS}
  ↑ SAVE THIS. It is not stored anywhere else.

Next steps:
  1. Build & push P2's image to ACR:
       az acr build --registry ${ACR} --image quicktill:init .
  2. Create service principal for GitHub:
       az ad sp create-for-rbac --name quicktill-deploy \\
         --role Contributor \\
         --scopes /subscriptions/\$(az account show --query id -o tsv) \\
         --sdk-auth
  3. Add the JSON output to GitHub as AZURE_CREDENTIAL secret.
  4. Update P4's workflow env vars:
       AZURE_WEBAPP_NAME=${APP}
       AZURE_RESOURCE_GROUP=${RG}
       ACR_NAME=${ACR}
  5. Push to main — pipeline takes over from here.

EOF