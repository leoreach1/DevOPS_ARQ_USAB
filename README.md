# DevOPS_ARQ_USAB · Laboratorio U3: CI/CD, seguridad y monitoreo

![CI](https://github.com/leoreach1/DevOPS_ARQ_USAB/actions/workflows/ci.yml/badge.svg)

**Maestría en Arquitectura de Software · Universidad de La Sabana**
Unidad 3: *Ecosistema DevOps: herramientas para CI/CD y monitoreo*. Actividad 1: Laboratorio técnico (evaluativa).

Pipeline CI/CD completo para una API REST en Node.js con **GitHub Actions** (CI), **Jenkins** (CD), **SonarQube** y **Snyk** (seguridad *shift-left*), **Docker** y **Kubernetes** (empaquetado y orquestación), y **Prometheus** con **Grafana** (observabilidad y alertas).

> Documento técnico completo: [`docs/DOCUMENTACION_TECNICA_U3.md`](docs/DOCUMENTACION_TECNICA_U3.md) · Informe de seguridad: [`docs/INFORME_SEGURIDAD.md`](docs/INFORME_SEGURIDAD.md)

---

## Arquitectura

```mermaid
flowchart LR
  Dev[Desarrollador] -->|git push / PR| GH[(GitHub)]
  GH --> CI[GitHub Actions<br/>lint · test · cobertura]
  CI --> SQ[SonarQube<br/>SAST]
  CI --> SN[Snyk<br/>SCA + contenedor]
  CI --> DB[Docker build<br/>+ smoke test]
  GH --> J[Jenkins CD]
  J --> IMG[Imagen Docker] --> SNI[Snyk imagen] --> HUB[(DockerHub)]
  HUB --> K8S[Kubernetes<br/>Deployment x2 + NodePort]
  K8S -->|/metrics| P[Prometheus] --> G[Grafana<br/>dashboard + alertas]
```

## Estructura del repositorio

```text
.
├── .github/workflows/ci.yml          # CI: lint, pruebas, SonarQube, Snyk, Docker build
├── app/                              # API Node.js 20 + Express + prom-client
│   ├── src/app.js                    # /, /health, /metrics, /api/items
│   ├── tests/app.test.js             # Jest + Supertest (genera coverage/lcov.info)
│   ├── package.json · package-lock.json · .eslintrc.json
├── k8s/
│   ├── deployment.yaml               # 2 réplicas, probes, límites, anotaciones Prometheus
│   └── service.yaml                  # NodePort 30080
├── monitoring/
│   ├── docker-compose.lab.yml        # App + Jenkins + SonarQube + Prometheus + Grafana
│   ├── prometheus.yml · alert.rules.yml
│   ├── jenkins/Dockerfile            # Jenkins con Docker CLI, Node 20, kubectl y Snyk
│   └── grafana/                      # Datasource, dashboard y alertas provisionados
├── docs/                             # Documento técnico e informe de seguridad
├── scripts/verify-lab.sh             # Verificación HTTP de todo el laboratorio
├── Dockerfile · .dockerignore        # Imagen multi-stage node:20-alpine, usuario no-root
├── Jenkinsfile                       # CD declarativo en 6 etapas (+ SonarQube)
└── sonar-project.properties
```

## Herramientas

| Herramienta | Rol en el pipeline | Archivo |
|---|---|---|
| GitHub Actions | Integración continua en cada `push`/`pull_request` a `main` y `develop` | `.github/workflows/ci.yml` |
| Jenkins | Entrega continua: build, escaneo, publicación y despliegue | `Jenkinsfile` |
| SonarQube / SonarCloud | Análisis estático (SAST), cobertura y Quality Gate | `sonar-project.properties` |
| Snyk | Vulnerabilidades en dependencias npm (SCA) y en la imagen | `ci.yml`, `Jenkinsfile` |
| Docker | Artefacto inmutable, multi-stage, usuario no-root | `Dockerfile` |
| Kubernetes | Orquestación: réplicas, *rolling update*, probes y límites | `k8s/` |
| Prometheus | Recolección de métricas y reglas de alerta | `monitoring/prometheus.yml` |
| Grafana | Dashboard (estado, tráfico, CPU, memoria) y alertas | `monitoring/grafana/` |

---

## Inicio rápido

### 1. Aplicación en local
```bash
cd app
npm ci
npm test          # 8 pruebas + reporte de cobertura en app/coverage/lcov.info
npm run lint
npm start         # http://localhost:3000  (/health, /metrics, /api/items)
```

### 2. Laboratorio completo (Jenkins, SonarQube, Prometheus, Grafana)
```bash
docker compose -f monitoring/docker-compose.lab.yml up -d --build
./scripts/verify-lab.sh
```

| Servicio | URL | Credenciales |
|---|---|---|
| App | http://localhost:3000 | — |
| Jenkins | http://localhost:8080 | `docker exec devops-u3-jenkins cat /var/jenkins_home/secrets/initialAdminPassword` |
| SonarQube | http://localhost:9000 | `admin` / `admin` (pide cambio) |
| Prometheus | http://localhost:9090 | — |
| Grafana | http://localhost:3001 | `admin` / `admin123` |

Para generar tráfico y ver el dashboard moverse:
```bash
for i in $(seq 1 300); do curl -s localhost:3000/api/items >/dev/null; sleep 0.2; done
```

### 3. Despliegue en Kubernetes (Docker Desktop o Minikube)
```bash
docker build -t <tu-usuario>/devops-u3-app:latest .
# Minikube: minikube image load <tu-usuario>/devops-u3-app:latest
sed "s|DOCKERHUB_USER|<tu-usuario>|" k8s/deployment.yaml | kubectl apply -f -
kubectl apply -f k8s/service.yaml
kubectl rollout status deployment/devops-u3-app
kubectl get pods -l app=devops-u3-app
curl http://localhost:30080/health     # Minikube: minikube service devops-u3-service --url
```
Prometheus (docker compose) también raspa el Service NodePort en `host.docker.internal:30080` (job `devops-u3-app-k8s`).

---

## Configuración de secretos

**GitHub → Settings → Secrets and variables → Actions**

| Secreto | Valor |
|---|---|
| `SONAR_TOKEN` | Token de SonarCloud (My Account → Security) |
| `SONAR_HOST_URL` | `https://sonarcloud.io` |
| `SNYK_TOKEN` | Token de https://app.snyk.io/account |

Sin estos secretos el CI no falla: omite el paso y deja un aviso en el log y en el resumen del job.

**Jenkins → Manage Jenkins → Credentials (Global)**

| ID | Tipo | Uso |
|---|---|---|
| `dockerhub-credentials` | Username with password | Usuario y *access token* de DockerHub |
| `kubeconfig` | Secret file | kubeconfig del clúster (en Docker Desktop cambie `127.0.0.1` por `kubernetes.docker.internal`) |
| `snyk-token` | Secret text | Opcional: escaneo de la imagen |
| `sonar-token` | Secret text | Opcional: análisis contra el SonarQube local |

Cree un job **Pipeline → Pipeline script from SCM** apuntando a este repositorio (rama `main`, script `Jenkinsfile`) y ejecútelo con **Build with Parameters**, indicando su `DOCKERHUB_USER`.

---

## Licencia
MIT. Proyecto académico.
