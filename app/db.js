// app/db.js
// Centralised database pool. The pool size is deliberately configurable
// so the health check (T7) can validate production-representative
// concurrency, not just a single connection.

const { Pool } = require("pg");

const poolConfig = {
  connectionString: process.env.DATABASE_URL,
  max: parseInt(process.env.DB_POOL_MAX || "10", 10), // production pool size
  idleTimeoutMillis: 30000,
  connectionTimeoutMillis: 3000, // fail fast, not hang
  ssl: process.env.DB_SSL === "true" ? { rejectUnauthorized: false } : false,
};

const pool = new Pool(poolConfig);

pool.on("error", (err) => {
  console.error("[db] Unexpected idle client error:", err.message);
});

module.exports = { pool };
