
### Phase 0.3: Failure-Mode Brainstorm

**Three Specific Ways a Deploy Could Cause Visible Downtime Despite Blue-Green:**

**Failure Mode 1: Health check passes but real checkout path is broken.**

The `/health/ready` endpoint checks database connectivity, but the payment gateway integration has a broken API key after the swap (slot-sticky config drift). The gate passes because it only tests the database. Customers hit production and every checkout fails at payment.

**Defence:** Add a `GET /health/checkout-dry-run` endpoint that validates payment gateway connectivity (auth token valid, test ping succeeds) without charging a card. Include this in health check's gate criteria. *Implementation note: If payment gateway dry-run is not feasible within scope, document this as a known limitation and add Azure Monitor alert on checkout failure rate as compensating control.*

---

**Failure Mode 2: Warm-up is incomplete — app returns 200 before connection pools are primed.**

The container starts and `/health/ready` returns `200` because the database responds to a single `SELECT 1`. But the connection pool has only 1 connection configured, and after swap, production traffic exhausts it immediately. The first 10–20 real requests get `503` (pool exhausted) before the pool scales.

**Defence:** Configure `WEBSITE_SWAP_WARMUP_PING_PATH=/health/ready` on the staging slot. Azure will not complete the swap until this endpoint returns the configured success status . Additionally, the health check body should include `"pool_ready":true` only after the pool has successfully opened `N` connections (e.g., 5) during initialization.[](https://docs.azure.cn/pt-br/app-service/deploy-staging-slots?tabs=portal#1)[](https://docs.azure.cn/es-es/app-service/deploy-staging-slots?tabs=portal#route-traffic#1)

---

**Failure Mode 3: Slot-sticky configuration creates post-swap behavior change.**

A connection string or app setting is marked as "slot setting" (sticky). The staging slot has a valid staging database connection string. Production slot has the production connection string. After swap, the application that was working in staging now reads the production connection string — which is misconfigured or points to a database the app cannot reach.

**Defence:** Use `az webapp deployment slot swap --action preview` first. This applies the target slot's settings to the source slot  **without completing the swap** , allowing verification that the app works with production's configuration . Only after preview verification passes should the final swap execute.
