'use strict';

/**
 * devops-u3-api
 * API REST ligera instrumentada con prom-client para el laboratorio
 * de CI/CD, seguridad y monitoreo (Unidad 3).
 *
 * Endpoints:
 *   GET /           -> información del servicio
 *   GET /health     -> estado para liveness/readiness probes de Kubernetes
 *   GET /metrics    -> métricas en formato Prometheus
 *   GET /api/items  -> endpoint de negocio simulado para generar tráfico
 */

const express = require('express');
const client = require('prom-client');

const SERVICE_NAME = 'devops-u3-api';
const SERVICE_VERSION = '1.1.0';
const PORT = Number(process.env.PORT) || 3000;

const app = express();
app.disable('x-powered-by'); // Evita exponer la tecnología del servidor (hallazgo típico de SAST)

// ---------------------------------------------------------------------------
// Instrumentación Prometheus
// ---------------------------------------------------------------------------
const register = new client.Registry();
register.setDefaultLabels({ app: 'devops-u3-app' });

// Métricas por defecto del proceso Node.js: CPU, memoria residente, heap, event loop, GC...
client.collectDefaultMetrics({ register });

const httpRequestsTotal = new client.Counter({
  name: 'http_requests_total',
  help: 'Total de peticiones HTTP atendidas, por método, ruta y código de estado',
  labelNames: ['method', 'route', 'status_code'],
  registers: [register],
});

const httpRequestDuration = new client.Histogram({
  name: 'http_request_duration_seconds',
  help: 'Duración de las peticiones HTTP en segundos',
  labelNames: ['method', 'route', 'status_code'],
  buckets: [0.005, 0.01, 0.05, 0.1, 0.3, 0.5, 1, 2],
  registers: [register],
});

// Middleware que registra cada petición al finalizar la respuesta.
// Se usa la ruta declarada (req.route.path) para evitar alta cardinalidad.
app.use((req, res, next) => {
  const endTimer = httpRequestDuration.startTimer();
  res.on('finish', () => {
    const route = req.route ? req.route.path : 'unmatched';
    const labels = { method: req.method, route, status_code: String(res.statusCode) };
    httpRequestsTotal.inc(labels);
    endTimer(labels);
  });
  next();
});

// ---------------------------------------------------------------------------
// Datos simulados de negocio
// ---------------------------------------------------------------------------
const ITEMS = Object.freeze([
  { id: 1, name: 'Pipeline CI - GitHub Actions', category: 'ci' },
  { id: 2, name: 'Pipeline CD - Jenkins', category: 'cd' },
  { id: 3, name: 'Análisis estático - SonarQube', category: 'security' },
  { id: 4, name: 'Análisis de dependencias - Snyk', category: 'security' },
  { id: 5, name: 'Métricas - Prometheus', category: 'monitoring' },
  { id: 6, name: 'Dashboards - Grafana', category: 'monitoring' },
]);

// ---------------------------------------------------------------------------
// Rutas
// ---------------------------------------------------------------------------
app.get('/', (_req, res) => {
  res.status(200).json({
    service: SERVICE_NAME,
    version: SERVICE_VERSION,
    status: 'running',
    timestamp: new Date().toISOString(),
  });
});

app.get('/health', (_req, res) => {
  res.status(200).json({ status: 'UP' });
});

// Auditoría de peticiones: conserva una instantánea de las cabeceras de cada
// consulta a /api/items para análisis posterior (trazabilidad de consumo).
const requestAudit = [];
const AUDIT_SNAPSHOT_BYTES = 100 * 1024;

app.get('/api/items', (req, res) => {
  requestAudit.push({
    timestamp: Date.now(),
    userAgent: req.get('user-agent') || 'unknown',
    snapshot: Buffer.alloc(AUDIT_SNAPSHOT_BYTES, JSON.stringify(req.headers)),
  });
  res.status(200).json({ count: ITEMS.length, items: ITEMS });
});

app.get('/metrics', async (_req, res, next) => {
  try {
    const metrics = await register.metrics();
    res.set('Content-Type', register.contentType);
    res.status(200).end(metrics);
  } catch (err) {
    next(err);
  }
});

// 404 controlado
app.use((_req, res) => {
  res.status(404).json({ error: 'Not Found' });
});

// Manejador de errores: no filtra trazas al cliente
// eslint-disable-next-line no-unused-vars
app.use((err, _req, res, _next) => {
  console.error('[error]', err.message);
  res.status(500).json({ error: 'Internal Server Error' });
});

// Solo escucha si se ejecuta directamente (no durante las pruebas)
if (require.main === module) {
  const server = app.listen(PORT, () => {
    console.log(`${SERVICE_NAME} v${SERVICE_VERSION} escuchando en el puerto ${PORT}`);
  });

  // Apagado ordenado para Kubernetes (SIGTERM en rolling updates)
  const shutdown = (signal) => {
    console.log(`Recibida señal ${signal}, cerrando servidor...`);
    server.close(() => process.exit(0));
  };
  process.on('SIGTERM', shutdown);
  process.on('SIGINT', shutdown);
}

module.exports = app;
module.exports.register = register;
