const AWSXRay = require("aws-xray-sdk");
const express = require("express");
const mysql = require("mysql2/promise");
const os = require("os");
const path = require("path");

const app = express();
const PORT = process.env.PORT || 8080;

// X-Ray middleware - must be added before routes
app.use(AWSXRay.express.openSegment("observability-capstone-app"));

app.use(express.static(path.join(__dirname, "public")));

// DB connection config - pulled from env vars set by ECS task definition
const dbConfig = {
  host: process.env.DB_HOST,
  user: process.env.DB_USER,
  password: process.env.DB_PASSWORD,
  database: process.env.DB_NAME,
  connectTimeout: 5000,
};

app.get("/api/status", (req, res) => {
  res.json({
    status: "ok",
    hostname: os.hostname(),
    timestamp: new Date().toISOString(),
  });
});

// ALB health check target
app.get("/health", (req, res) => {
  res.status(200).send("OK");
});

// Deliberately returns 500 - for testing ALB 5xx alarm
app.get("/error", (req, res) => {
  console.error("Simulated error triggered");
  res.status(500).json({ error: "Simulated internal server error" });
});

// Deliberately slow + hits RDS - for testing latency + slow query correlation
app.get("/slow", async (req, res) => {
  try {
    const conn = await mysql.createConnection(dbConfig);
    await conn.query("SELECT SLEEP(3)");
    await conn.end();
    res.json({ message: "Slow query completed", delaySeconds: 3 });
  } catch (err) {
    console.error("DB error on /slow:", err.message);
    res.status(500).json({ error: "Database error", detail: err.message });
  }
});

// Busy-loop briefly - for testing ECS CPU alarm
app.get("/cpu-spike", (req, res) => {
  const end = Date.now() + 5000;
  while (Date.now() < end) {
    Math.sqrt(Math.random());
  }
  res.json({ message: "CPU spike complete", durationSeconds: 5 });
});

app.use(AWSXRay.express.closeSegment());

app.listen(PORT, () => {
  console.log(`App listening on port ${PORT}`);
});
