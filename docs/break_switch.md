
# Health Check Break Switch

## Purpose

Provides a deterministic, environment-variable-controlled way to make
`GET /health/ready` return 503 without editing code. Used by P5 to
trigger the mandatory caught-bad-deploy test (T20) and rollback
demonstration (T21).

## Control

| Env var               | Value             | Effect                                                         |
| --------------------- | ----------------- | -------------------------------------------------------------- |
| `HEALTH_FORCE_FAIL` | `true`          | `/health/ready` returns 503 with `reason:"forced_failure"` |
| `HEALTH_FORCE_FAIL` | unset / `false` | Normal operation                                               |

## How to trigger in the pipeline

The GitHub Actions workflow reads a repository variable. Set it in
Settings → Variables, or pass it via the workflow dispatch input.

## How to trigger locally

```bash
HEALTH_FORCE_FAIL=true npm start
curl -i localhost:8080/health/ready
# → HTTP/1.1 503 ... {"status":"not_ready","reason":"forced_failure"}
```
