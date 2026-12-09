#!/usr/bin/env bash
set -euo pipefail

# Usage: ./infra/provision.sh [RESOURCE_GROUP] [LOCATION] [UNIQUE_SUFFIX]
RG="${1:-rg-quicktill-prod}"
LOCATION="${2:-southafricanorth}"
SUFFIX="${3:-qtgroup5}"

PLAN="plan-quicktill-${SUFFIX}"
APP="app-quicktill-${SUFFIX}"
ACR="acrquicktill${SUFFIX}"
DB_SERVER="pg-quicktill-${SUFFIX}"
DB_NAME="quicktilldb"
DB_ADMIN="qtadmin"
DB_PASS="${DB_PASS:-P@ssw0rd12345!}"

echo "=== 1. Creating Resource Group ($RG) ==="
az group create --name "$RG" --location "$LOCATION" --output none

echo "=== 2. Creating Standard S1 App Service Plan (Required for Slots) ==="
az appservice plan create \
  --name "$PLAN" \
  --resource-group "$RG" \
  --sku S1 \
  --is-linux \
  --output none

echo "=== 3. Creating Azure Container Registry ($ACR) ==="
az acr create \
  --resource-group "$RG" \
  --name "$ACR" \
  --sku Basic \
  --admin-enabled true \
  --output none

ACR_LOGIN_SERVER=$(az acr show --name "$ACR" --query loginServer -o tsv)
ACR_USER=$(az acr credential show --name "$ACR" --query username -o tsv)
ACR_PASS=$(az acr credential show --name "$ACR" --query "passwords[0].value" -o tsv)

echo "=== 4. Creating Web App & Staging Slot ($APP) ==="
az webapp create \
  --resource-group "$RG" \
  --plan "$PLAN" \
  --name "$APP" \
  --deployment-container-image-name "nginx:alpine" \
  --output none

if ! az webapp deployment slot list --name "$APP" --resource-group "$RG" --query "[?name=='staging']" -o tsv | grep -q "staging"; then
  az webapp deployment slot create \
    --name "$APP" \
    --resource-group "$RG" \
    --slot staging \
    --output none
fi

echo "=== 5. Provisioning PostgreSQL Flexible Server ($DB_SERVER) ==="
if ! az postgres flexible-server show --resource-group "$RG" --name "$DB_SERVER" --output none 2>/dev/null; then
  az postgres flexible-server create \
    --resource-group "$RG" \
    --name "$DB_SERVER" \
    --location "$LOCATION" \
    --admin-user "$DB_ADMIN" \
    --admin-password "$DB_PASS" \
    --sku-name Standard_B1ms \
    --tier Burstable \
    --public-access 0.0.0.0 \
    --yes \
    --output none
fi

az postgres flexible-server db create \
  --resource-group "$RG" \
  --server-name "$DB_SERVER" \
  --name "$DB_NAME" \
  --output none

CONN_STR="postgres://${DB_ADMIN}:${DB_PASS}@${DB_SERVER}.postgres.database.azure.com:5432/${DB_NAME}?sslmode=require"

echo "=== 6. Wiring Shared App Settings & ACR Credentials ==="
for SLOT_ARG in "" "--slot staging"; do
  az webapp config container set \
    --name "$APP" \
    --resource-group "$RG" \
    $SLOT_ARG \
    --docker-registry-server-url "https://${ACR_LOGIN_SERVER}" \
    --docker-registry-server-user "$ACR_USER" \
    --docker-registry-server-password "$ACR_PASS" \
    --output none

  az webapp config appsettings set \
    --resource-group "$RG" \
    --name "$APP" \
    $SLOT_ARG \
    --settings \
      DATABASE_URL="$CONN_STR" \
      WEBSITES_PORT=8080 \
      HEALTH_FORCE_FAIL="false" \
    --output none
done

echo "=== 7. Configuring Staging Warm-Up & Slot-Sticky Break Switch ==="
az webapp config appsettings set \
  --resource-group "$RG" \
  --name "$APP" \
  --slot staging \
  --settings \
    WEBSITE_SWAP_WARMUP_PING_PATH="/health/ready" \
    WEBSITE_SWAP_WARMUP_PING_STATUSES="200" \
  --output none

az webapp config appsettings set \
  --resource-group "$RG" \
  --name "$APP" \
  --slot staging \
  --slot-settings HEALTH_FORCE_FAIL="false" \
  --output none

echo "=== Provisioning Complete ==="
echo "Production URL: https://${APP}.azurewebsites.net"
echo "Staging URL:    https://${APP}-staging.azurewebsites.net"
