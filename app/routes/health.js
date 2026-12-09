// app/routes/health.js
// The GATE. This endpoint must be capable of failing for the right
// reasons — DB unreachable, DB slow, pool not ready — not just
// returning 200 whenever the process is alive.
//
// Criteria (T1):
//   1. HTTP 200 only on success
//   2. body contains "status":"ready"
//   3. body contains "checks":{"database":"up"}
//   4. real SELECT 1 round-trip
//   5. responds in < 2s
//   6. pool_ready: at least DB_POOL_HEALTH_MIN concurrent connections open
//   7. anonymous, no auth
//
// Also exposes /health/live — liveness only, no DB. Used by the
// container platform, NOT used as the swap gate.

const express = require("express");
const router = express.Router();
const { pool } = require("../db");

const DB_QUERY_TIMEOUT_MS = 2000;
const DB_POOL_HEALTH_MIN = parseInt(process.env.DB_POOL_HEALTH_MIN || "5", 10);
const LATENCY_BUDGET_MS = 2000;

// -----------------------------------------------------------------
// Break switch (T8): force the readiness check to fail.
// Controlled by HEALTH_FORCE_FAIL env var. Used by P5 to trigger
// the caught-bad-deploy test (T20) without editing code.
// -----------------------------------------------------------------
function forceFailRequested() {
  return String(process.env.HEALTH_FORCE_FAIL || "").toLowerCase() === "true";
}

// -----------------------------------------------------------------
// Database check: opens DB_POOL_HEALTH_MIN concurrent connections
// and runs a SELECT 1 on each. This validates that the pool can
// handle production-representative concurrency, not just 1 query.
// -----------------------------------------------------------------
async function checkDatabase() {
  if (forceFailRequested()) {
    return { ok: false, reason: "forced_failure" };
  }

  const started = Date.now();

  try {
    // Acquire N concurrent connections and run SELECT 1 on each.
    const tasks = Array.from({ length: DB_POOL_HEALTH_MIN }, () =>
      pool.query({
        text: "SELECT 1 AS ok",
        query_timeout: DB_QUERY_TIMEOUT_MS,
      }),
    );

    const results = await Promise.all(tasks);

    // All queries must have returned exactly one row with ok = 1.
    const allOk = results.every(
      (r) => r.rows && r.rows.length === 1 && r.rows[0].ok === 1,
    );

    if (!allOk) {
      return { ok: false, reason: "query_result_mismatch" };
    }

    return { ok: true, durationMs: Date.now() - started };
  } catch (err) {
    console.error("[health] database check failed:", err.message);
    return { ok: false, reason: err.message };
  }
}

// -----------------------------------------------------------------
// /health/ready — the swap gate. Any failure returns 503.
// -----------------------------------------------------------------
router.get("/ready", async (_req, res) => {
  const started = Date.now();
  const db = await checkDatabase();
  const elapsed = Date.now() - started;

  const ready = db.ok && elapsed < LATENCY_BUDGET_MS;

  const body = {
    status: ready ? "ready" : "not_ready",
    checks: {
      database: db.ok ? "up" : "down",
    },
    latency_ms: elapsed,
    timestamp: new Date().toISOString(),
  };

  if (!ready) {
    body.reason = db.ok ? "latency_budget_exceeded" : db.reason;
    return res.status(503).json(body);
  }

  return res.status(200).json(body);
});

// -----------------------------------------------------------------
// /health/live — liveness only, no dependencies. NOT the gate.
// -----------------------------------------------------------------
router.get("/live", (_req, res) => res.status(200).json({ status: "alive" }));

// -----------------------------------------------------------------
// /health/checkout-dry-run — validates the checkout dependency path
// (defence-in-depth for failure mode #1: payment gateway broken).
// By default this is a no-op success; extend if a real gateway
// integration is present.
// -----------------------------------------------------------------
router.get("/checkout-dry-run", async (_req, res) => {
  // If a payment gateway is configured, test its auth here.
  // For this capstone, we treat the DB round-trip as the checkout
  // dependency and rely on /ready for it.
  return res.status(200).json({ status: "ok", gateway: "not_configured" });
});

module.exports = router;
