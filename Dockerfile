# -----------------------------------------------------------------------------
# devops-u3-api - Imagen de producción multi-stage sobre node:20-alpine
# Build context: raíz del repositorio  ->  docker build -t devops-u3-app .
# -----------------------------------------------------------------------------

# --- Etapa 1: instalación de dependencias de producción ----------------------
FROM node:20-alpine AS deps
WORKDIR /app
COPY app/package*.json ./
RUN npm ci --omit=dev --no-audit --no-fund && npm cache clean --force

# --- Etapa 2: imagen final mínima ---------------------------------------------
FROM node:20-alpine AS runtime

LABEL org.opencontainers.image.title="devops-u3-app" \
      org.opencontainers.image.description="API REST instrumentada con Prometheus - Laboratorio U3 DevOps" \
      org.opencontainers.image.version="1.0.0"

ENV NODE_ENV=production \
    PORT=3000

WORKDIR /app

# Aplica parches de seguridad del sistema base (reduce hallazgos de Snyk container)
RUN apk upgrade --no-cache

# Dependencias y código propiedad del usuario no-root 'node'
COPY --from=deps --chown=node:node /app/node_modules ./node_modules
COPY --chown=node:node app/package*.json ./
COPY --chown=node:node app/src ./src

# Buenas prácticas DevSecOps: nunca ejecutar como root
USER node

EXPOSE 3000

# Healthcheck nativo de Docker (Kubernetes usa sus propias probes)
HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
  CMD wget -qO- http://127.0.0.1:3000/health || exit 1

CMD ["node", "src/app.js"]
