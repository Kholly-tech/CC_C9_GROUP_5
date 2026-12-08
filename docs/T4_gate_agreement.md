##### **Agreement Checklist (must all be ticked):**

**□** P2 confirms `/health/ready` returns `200` only when DB `SELECT 1` succeeds and completes in <2s

**□** P2 confirms endpoint returns `503` when `HEALTH_FORCE_FAIL=true` (break switch from T8)

**□** P4 confirms pipeline gate step checks HTTP status **AND** response body (`"status":"ready"`)

**□** P4 confirms pipeline gate step calls `exit 1` on failure, not `|| true`

**□** P4 confirms swap step has `if: success()` guard

**□** Both agree on the exact staging URL used for testing
