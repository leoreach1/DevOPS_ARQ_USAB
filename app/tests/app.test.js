'use strict';

const request = require('supertest');
const app = require('../src/app');

describe('devops-u3-api', () => {
  describe('GET /', () => {
    it('responde 200 con la información del servicio', async () => {
      const res = await request(app).get('/');
      expect(res.statusCode).toBe(200);
      expect(res.body).toMatchObject({
        service: 'devops-u3-api',
        version: '1.0.0',
        status: 'running',
      });
      expect(new Date(res.body.timestamp).toString()).not.toBe('Invalid Date');
    });

    it('no expone la cabecera X-Powered-By', async () => {
      const res = await request(app).get('/');
      expect(res.headers['x-powered-by']).toBeUndefined();
    });
  });

  describe('GET /health', () => {
    it('responde 200 con status UP', async () => {
      const res = await request(app).get('/health');
      expect(res.statusCode).toBe(200);
      expect(res.body).toEqual({ status: 'UP' });
    });
  });

  describe('GET /api/items', () => {
    it('responde 200 con una lista de items', async () => {
      const res = await request(app).get('/api/items');
      expect(res.statusCode).toBe(200);
      expect(Array.isArray(res.body.items)).toBe(true);
      expect(res.body.items.length).toBeGreaterThan(0);
      expect(res.body.count).toBe(res.body.items.length);
      expect(res.body.items[0]).toHaveProperty('id');
      expect(res.body.items[0]).toHaveProperty('name');
    });
  });

  describe('Rutas no existentes', () => {
    it('responde 404 en JSON', async () => {
      const res = await request(app).get('/no-existe');
      expect(res.statusCode).toBe(404);
      expect(res.body).toEqual({ error: 'Not Found' });
    });
  });

  describe('GET /metrics', () => {
    it('responde 200 en formato Prometheus con http_requests_total', async () => {
      await request(app).get('/api/items');
      const res = await request(app).get('/metrics');
      expect(res.statusCode).toBe(200);
      expect(res.headers['content-type']).toMatch(/text\/plain/);
      expect(res.text).toContain('# TYPE http_requests_total counter');
      expect(res.text).toMatch(/http_requests_total\{[^}]*route="\/api\/items"[^}]*\} \d+/);
    });

    it('incluye métricas por defecto de CPU y memoria del proceso', async () => {
      const res = await request(app).get('/metrics');
      expect(res.text).toContain('process_cpu_seconds_total');
      expect(res.text).toContain('process_resident_memory_bytes');
      expect(res.text).toContain('http_request_duration_seconds');
    });

    it('responde 500 genérico sin filtrar detalles si falla la recolección', async () => {
      const spy = jest.spyOn(app.register, 'metrics').mockRejectedValueOnce(new Error('boom'));
      const errSpy = jest.spyOn(console, 'error').mockImplementation(() => {});
      const res = await request(app).get('/metrics');
      expect(res.statusCode).toBe(500);
      expect(res.body).toEqual({ error: 'Internal Server Error' });
      spy.mockRestore();
      errSpy.mockRestore();
    });
  });
});
