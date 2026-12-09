
# QuickTill CI/CD Pipeline — Blue-Green Deployment

## Purpose

Automated, gated deployment of QuickTill to Azure App Service using
blue-green deployment slots. The pipeline ensures zero observable
downtime and prevents broken versions from reaching customers.

## Pipeline Stages

Push to main
│
▼
┌─────────────────────────────────────────────────────────────┐
│ JOB 1: deploy-staging │
│ 1. Build Docker image │
│ 2. Push to ACR │
│ 3. Deploy to STAGING slot (green) │
│ Production: UNTOUCHED (blue serves traffic) │
└─────────────────────────────────────────────────────────────┘
│ (needs: deploy-staging)
▼
┌─────────────────────────────────────────────────────────────┐
│ JOB 2: swap-production │
│ │
│ ╔═══════════════════════════════════════════════════════╗ │
│ ║ STEP: "HEALTH GATE: Verify staging is ready" ║ │
│ ║ Polls /health/ready (10x, 30s interval) ║ │
│ ║ Checks: HTTP 200 AND "database":"up" AND ║ │
│ ║ "status":"ready" ║ │
│ ║ On FAIL: exit 1 → swap never runs, production safe ║ │
│ ╚═══════════════════════════════════════════════════════╝ │
│ │ │
│ ▼ (only if gate passed) │
│ ┌─────────────────────────────────────────────────────┐ │
│ │ SWAP: Preview swap (validate config transfer) │ │
│ │ VERIFY: Post-preview health check │ │
│ │ SWAP: Complete swap (staging → production) │ │
│ └─────────────────────────────────────────────────────┘ │
│ │ │
│ ▼ │
│ ┌─────────────────────────────────────────────────────┐ │
│ │ VERIFY: Post-swap production health (5 min) │ │
│ │ On FAIL: ROLLBACK (reverse swap, automatic) │ │
│ └─────────────────────────────────────────────────────┘ │
└─────────────────────────────────────────────────────────────┘
