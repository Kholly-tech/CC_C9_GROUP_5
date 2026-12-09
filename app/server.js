// app/server.js
// Express app entrypoint. Wires the real checkout route and the
// health routes. Listens on PORT (default 6000 for App Service Linux).

const express = require("express");
const healthRoutes = require("./routes/health");
const checkoutRoutes = require("./routes/checkout");

const app = express();
app.use(express.json());

// Root — deliberately trivial, NOT the health check.
app.get("/", (_req, res) => res.send("QuickTill API"));

app.use("/health", healthRoutes);
app.use("/", checkoutRoutes);

// 404 fallback
app.use((_req, res) => res.status(404).json({ error: "not_found" }));

const PORT = process.env.PORT || 6000;
app.listen(PORT, () => {
  console.log(`[quicktill] listening on port ${PORT}`);
});

module.exports = app; // exported for testing
