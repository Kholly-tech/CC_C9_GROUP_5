
### Phase 0.2: Swap and Rollback Sequence

**Ordered Deployment Steps:**

| Step | Action                                                                                         | Gate / Trigger                                                                                                                                    | Who Executes                |
| ---- | ---------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------- |
| 1    | Build Docker image from `main` branch, tag with commit SHA                                   | CI build succeeds                                                                                                                                 | GitHub Actions              |
| 2    | Push image to container registry (ACR or GHCR)                                                 | Push succeeds                                                                                                                                     | GitHub Actions              |
| 3    | Deploy image to **staging (green)** slot only                                            | `az webapp deploy` returns success                                                                                                              | GitHub Actions              |
| 4    | **HEALTH GATE** — Poll `GET /health/ready` on staging URL                             | Loop max 10 attempts, 30s apart. Pass ONLY if criteria from health check met. On fail → **exit 1, abort pipeline. Production untouched.** | GitHub Actions (named step) |
| 5    | **SWAP** — Swap staging → production via `az webapp deployment slot swap`            | Only runs if Step 4 passed (`if: success()` in YAML)                                                                                            | GitHub Actions              |
| 6    | **POST-SWAP VERIFICATION** — Poll `GET /health/ready` on production URL for 5 minutes | If any non-200 or invalid body → **trigger Step 7 automatically**                                                                          | GitHub Actions              |
| 7a   | **AUTOMATIC ROLLBACK** — Swap production back to previous slot                          | Triggered by Step 6 failure. Same `az webapp deployment slot swap` command reverses the swap.                                                   | GitHub Actions              |
| 7b   | **MANUAL ROLLBACK** — Human executes swap-back                                          | Triggered when human observes regression not caught by automated checks (e.g., business metric anomaly in Azure Monitor)                          | On-call engineer            |

**Critical Distinction:**

| Gate              | Owner                 | What It Checks                                 | What It Cannot Catch                        |
| ----------------- | --------------------- | ---------------------------------------------- | ------------------------------------------- |
| Step 4 (Our Gate) | Team (GitHub Actions) | Database connectivity, readiness body, latency | Payment gateway path (unless dry-run added) |
| Azure Warm-Up     | Azure App Service     | Instance returns any HTTP response             | Database health, business logic             |

**Rollback Window:** The previous production version remains in the staging slot after swap. Rollback is a swap operation (seconds), not a redeployment (minutes). This window closes only when a subsequent deploy overwrites the staging slot.
