// app/routes/checkout.js
// The REAL business endpoint. If this fails, customers see failures.
// The health check must exercise the same dependency path this uses.

const express = require("express");
const router = express.Router();
const { pool } = require("../db");

router.post("/checkout", async (req, res) => {
  const { cartId, amount, currency } = req.body || {};

  if (!cartId || !amount) {
    return res.status(400).json({ error: "cartId and amount are required" });
  }

  try {
    // Real database write — this is the path that must not break.
    const result = await pool.query(
      `INSERT INTO orders (cart_id, amount, currency, status, created_at)
       VALUES ($1, $2, $3, 'confirmed', NOW())
       RETURNING id, status, created_at`,
      [cartId, amount, currency || "USD"],
    );

    return res.status(201).json({
      orderId: result.rows[0].id,
      status: result.rows[0].status,
      createdAt: result.rows[0].created_at,
    });
  } catch (err) {
    console.error("[checkout] DB write failed:", err.message);
    return res.status(503).json({ error: "checkout_unavailable" });
  }
});

module.exports = router;
