Phase 0.1: Health Check Definition
Endpoint: GET /health/ready

Pass Criteria (ALL must be true):

| No  | Criterion                      | Specific Requirement                                                                                    | Why This Matters                                                                                     |
| --- | ------------------------------ | ------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| 1   | HTTP Status                    | Returns exactly 200 OK                                                                                  | Azure App Service warm-up checks status code; 204, 301, or 503 all fail the gate                     |
| 2   | Response Body — Status Field   | JSON body contains "status":"ready"                                                                     | Distinguishes "process alive" from "ready to serve checkout traffic"                                 |
| 3   | Response Body — Database Check | JSON body contains "checks":{"database":"up"}                                                           | Proves the app can reach the checkout database, not just that the container started                  |
| 4   | Database Round-Trip            | Endpoint executes a real SELECT 1 (or equivalent) against the checkout DB with a 2-second query timeout | A cached connection or TCP ping is insufficient; the gate must exercise the actual data path         |
| 5   | Latency Threshold              | Full response completes in under 2 seconds                                                              | A hung dependency returns slowly rather than failing fast; this catches degraded-but-not-dead states |
| 6   | No Authentication              | Endpoint accessible without auth headers                                                                | Azure's warm-up probe cannot authenticate; the endpoint must allow anonymous GET                     |
|     |                                |                                                                                                         |                                                                                                      |

## Things this endpoint must not do:

1. Return 200 unconditionally when the database is unreachable
2. Cache the database check result for longer than 10 seconds (stale health data defeats the gate)
3. Depend on optional services (e.g., analytics, logging) that are not required for checkout

### Explicit failure conditions (returns 503):

1. Database connection fails or times out
2. SELECT 1 query exceeds 2 seconds
3. Application initialization is incomplete (migrations not run, config not loaded)
