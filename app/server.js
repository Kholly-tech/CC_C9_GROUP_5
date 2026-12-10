// app/server.js
// Express app entrypoint. Wires the real checkout route and the
// health routes. Listens on PORT (default 6000 for App Service Linux).

const express = require("express");
const healthRoutes = require("./routes/health");
const checkoutRoutes = require("./routes/checkout");

const app = express();
app.use(express.json());

const PORT = process.env.PORT || 6000;

// Root — returns a simple page containing Image tag, NOT the health check.
app.get("/", async (_req, res) => {
  try {
    const r = await fetch(`http://localhost:${PORT}/health/ready`);
    const body = await r.text();
    res.type("html").send(`
      <h1>QuickTill</h1>
      <pre>${body}</pre>
      <p>Version: ${process.env.IMAGE_TAG || "unknown"}</p>
    `);
  } catch {
    res.status(503).send("<h1>QuickTill</h1><p>Health check failed</p>");
  }
});


app.use("/health", healthRoutes);
app.use("/", checkoutRoutes);

// 404 fallback
app.use((_req, res) => res.status(404).json({ error: "not_found" }));

app.listen(PORT, () => {
  console.log(`[quicktill] listening on port ${PORT}`);
});

module.exports = app; // exported for testing
