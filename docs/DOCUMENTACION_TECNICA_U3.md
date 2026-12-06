# Documento técnico · Laboratorio U3
## Pipeline CI/CD con seguridad integrada y monitoreo continuo

| | |
|---|---|
| **Programa** | Maestría en Arquitectura de Software · Universidad de La Sabana |
| **Unidad** | 3. Ecosistema DevOps: herramientas para CI/CD y monitoreo |
| **Actividad** | 1. Laboratorio técnico (evaluativa, individual) |
| **Estudiante** | _[Nombre completo]_ |
| **Repositorio** | https://github.com/leoreach1/DevOPS_ARQ_USAB |
| **Fecha** | _[dd/mm/aaaa]_ |

---

## Tabla de contenido
1. [Introducción y alcance](#1-introducción-y-alcance)
2. [Arquitectura de la solución](#2-arquitectura-de-la-solución)
3. [Flujo CI/CD de extremo a extremo](#3-flujo-cicd-de-extremo-a-extremo)
4. [Herramientas utilizadas y justificación](#4-herramientas-utilizadas-y-justificación)
5. [Integración de la seguridad](#5-integración-de-la-seguridad)
6. [Monitoreo y alertas](#6-monitoreo-y-alertas)
7. [Evidencias](#7-evidencias)
8. [Reflexión sobre eficiencia operativa](#8-reflexión-sobre-eficiencia-operativa)
9. [Conclusiones](#9-conclusiones)
10. [Referencias](#10-referencias)

---

## 1. Introducción y alcance

Este laboratorio implementa un pipeline de integración y entrega continua para una API REST (`devops-u3-api`), cuyo código vive en GitHub. El pipeline incorpora controles de seguridad desde las primeras etapas y deja la aplicación observable en ejecución. Responde a los cuatro objetivos de la guía:

1. **Pipeline CI/CD funcional**: GitHub Actions para CI y Jenkins para CD.
2. **Seguridad integrada**: SonarQube para análisis estático (SAST) y Snyk para vulnerabilidades en dependencias e imagen (SCA).
3. **Monitoreo**: Prometheus recolecta métricas y Grafana las visualiza con alertas básicas.
4. **Despliegue en Kubernetes** con manifiestos declarativos versionados.

La aplicación es deliberadamente pequeña: el objeto de estudio es la plataforma de entrega, no la lógica de negocio. Aun así, está instrumentada con métricas reales (no simuladas) y cubierta por pruebas automatizadas (85 % de líneas).

## 2. Arquitectura de la solución

```mermaid
flowchart TB
  subgraph DEV["Desarrollo"]
    D[Desarrollador] -->|commit| L[Repositorio local]
  end
  subgraph SCM["GitHub"]
    R[(DevOPS_ARQ_USAB)]
  end
  subgraph CI["Integración continua · GitHub Actions"]
    C1[Checkout + Node 20] --> C2[ESLint] --> C3[Jest + cobertura]
    C3 --> C4[SonarQube SAST]
    C3 --> C5[Snyk SCA npm]
    C4 & C5 --> C6[Docker build + smoke test] --> C7[Snyk contenedor]
  end
  subgraph CD["Entrega continua · Jenkins"]
    J1[Checkout] --> J2[Pruebas] --> J21[SonarQube] --> J3[Docker build]
    J3 --> J4[Snyk imagen] --> J5[Push DockerHub] --> J6[kubectl apply + rollout]
  end
  subgraph RUN["Ejecución · Kubernetes"]
    K1[Deployment devops-u3-app<br/>2 réplicas] --- K2[Service NodePort :30080]
  end
  subgraph OBS["Observabilidad"]
    P[Prometheus] --> G[Grafana<br/>dashboard + alertas]
  end
  L -->|push / PR| R
  R -->|webhook| CI
  R -->|SCM| CD
  J5 --> H[(DockerHub)] --> K1
  K1 -->|/metrics cada 15 s| P
```

**Componentes principales**

| Capa | Componente | Detalle |
|---|---|---|
| Aplicación | Node.js 20 + Express | Endpoints `/`, `/health`, `/api/items`, `/metrics` |
| Instrumentación | `prom-client` | Métricas por defecto del proceso (CPU, RSS, heap, event loop, GC), más `http_requests_total` (counter) y `http_request_duration_seconds` (histogram) |
| Artefacto | Docker multi-stage `node:20-alpine` | Solo dependencias de producción; usuario `node` (no-root); `HEALTHCHECK` |
| Orquestación | Kubernetes | 2 réplicas, *RollingUpdate* con `maxUnavailable: 0`, probes, requests/limits, `securityContext` restrictivo |
| Plataforma local | `docker-compose.lab.yml` | App, Jenkins, SonarQube, Prometheus y Grafana con un comando |

## 3. Flujo CI/CD de extremo a extremo

```mermaid
sequenceDiagram
  autonumber
  actor Dev as Desarrollador
  participant GH as GitHub
  participant GA as GitHub Actions
  participant SQ as SonarQube
  participant SN as Snyk
  participant JK as Jenkins
  participant HUB as DockerHub
  participant K8S as Kubernetes
  participant PR as Prometheus/Grafana
  Dev->>GH: git push / pull request (main, develop)
  GH->>GA: dispara ci.yml
  GA->>GA: npm ci · lint · test (lcov)
  GA->>SQ: análisis estático + cobertura
  SQ-->>GA: Quality Gate
  GA->>SN: test de dependencias npm
  GA->>GA: docker build + smoke test (/health, /metrics)
  GA->>SN: test de imagen (contenedor)
  GA-->>GH: estado del check (✔/✘) en el commit o PR
  Dev->>JK: Build with Parameters (o webhook tras merge a main)
  JK->>JK: checkout · pruebas · SonarQube · docker build
  JK->>SN: snyk container test
  JK->>HUB: docker push :BUILD_NUMBER y :latest
  JK->>K8S: kubectl apply + rollout status
  K8S-->>JK: rollout completado (2/2 pods Ready)
  PR->>K8S: scraping de /metrics cada 15 s
  PR-->>Dev: dashboard y alertas (memoria > 200 MB, instancia caída)
```

### 3.1 Integración continua: `.github/workflows/ci.yml`

| # | Paso | Propósito | Criterio de fallo |
|---|---|---|---|
| 1 | `actions/checkout@v4` (`fetch-depth: 0`) | Historial completo para el *new code* y el *blame* de SonarQube | — |
| 2 | `actions/setup-node@v4` (Node 20 + caché npm) | Entorno reproducible y builds más rápidos | — |
| 3 | `npm ci` · `npm run lint` · `npm test` | Calidad de estilo, pruebas unitarias y `lcov.info` | Error de lint o prueba fallida |
| 4 | SonarQube Scan | SAST, *code smells*, duplicación y cobertura | Configurable con el Quality Gate |
| 5 | Snyk (`snyk/actions/node`) | SCA de dependencias npm, umbral `high` | Informativo (`continue-on-error`), reporte JSON como artefacto |
| 6 | `docker build` + smoke test | Integridad del artefacto: la imagen arranca y expone `/health` y `/metrics` | La imagen no construye o no responde |
| 7 | Snyk (`snyk/actions/docker`) | Vulnerabilidades del sistema base y de la imagen | Informativo, reporte JSON |

Decisiones de diseño:
- **Degradación controlada**: si faltan `SONAR_TOKEN`, `SONAR_HOST_URL` o `SNYK_TOKEN`, el paso se omite con un `::warning` y una línea en el *Job Summary*. El pipeline no se rompe por configuración, pero la omisión queda visible.
- **`concurrency`** cancela ejecuciones obsoletas de la misma rama y ahorra minutos de ejecución.
- **`permissions: contents: read`** aplica mínimo privilegio al `GITHUB_TOKEN`.

### 3.2 Entrega continua: `Jenkinsfile`

| Etapa | Acción | Evidencia generada |
|---|---|---|
| 1. Clonar repositorio | `checkout scm` | Hash y mensaje del commit en el log |
| 2. Pruebas y verificación pre-build | `npm ci`, lint, `npm test` | `lcov.info` archivado |
| 2.1. Análisis estático | `sonarqube-scanner` contra el SonarQube local | Proyecto actualizado en http://localhost:9000 |
| 3. Construir imagen Docker | `docker build -t usuario/devops-u3-app:BUILD_NUMBER` | Imagen versionada e inmutable |
| 4. Auditoría de imagen (Snyk) | `snyk container test`, umbral `high` | `snyk-container-report.json`; etapa UNSTABLE si hay hallazgos |
| 5. Publicar en DockerHub | `withCredentials` + `docker login --password-stdin` + `push` | Tags `:BUILD_NUMBER` y `:latest` |
| 6. Desplegar en Kubernetes | `sed` de la imagen + `kubectl apply` + `rollout status` | `kubectl get deploy,pods,svc` en el log |
| `post` | `docker logout`, `rmi`, `prune`; mensajes de éxito, inestable o fallo | Agente limpio |

Decisiones de diseño:
- **Etiqueta inmutable por build** (`BUILD_NUMBER`) más `latest`: permite trazabilidad y `kubectl rollout undo` hacia una versión exacta. La anotación `kubernetes.io/change-cause` registra qué build produjo cada revisión.
- **Los manifiestos del repositorio no se modifican**: la imagen se inyecta con `sed | kubectl apply -f -`. Git sigue siendo la fuente de verdad (principio GitOps).
- **Secretos fuera del código**: todas las credenciales se leen desde el almacén de Jenkins y se enmascaran en el log.
- **Etapas de seguridad no bloqueantes, pero visibles**: `catchError(stageResult: 'UNSTABLE')` marca la etapa en amarillo sin detener la entrega. Es el punto de partida recomendado mientras el equipo calibra umbrales (ver §8).

### 3.3 Estrategia de ramas
- `develop`: integración diaria. Cada push ejecuta CI.
- `main`: rama liberable. Los PR desde `develop` deben pasar CI (se recomienda una regla de *branch protection* que exija el check **CI - Build, Test & Security**). Tras el merge, Jenkins entrega a Kubernetes.

## 4. Herramientas utilizadas y justificación

| Herramienta | Categoría | Por qué se eligió | Alternativas consideradas |
|---|---|---|---|
| **GitHub Actions** | CI | Nativa del repositorio: no hay infraestructura que mantener, el estado se ve en cada PR, tiene un *marketplace* de acciones oficiales (Sonar, Snyk) y es gratuita para repos públicos | GitLab CI, CircleCI |
| **Jenkins** | CD | Control total del entorno de despliegue (acceso a la red del clúster y a credenciales internas), pipeline como código declarativo y un ecosistema de plugins maduro. Separar CI (nube) de CD (infraestructura propia) reduce la superficie de exposición de credenciales del clúster | Argo CD (GitOps *pull*), Spinnaker |
| **SonarQube / SonarCloud** | SAST | Estándar de la industria para la calidad de código: detecta bugs, vulnerabilidades, *security hotspots* y deuda técnica, con Quality Gates sobre código nuevo | ESLint security plugins, CodeQL, Semgrep |
| **Snyk** | SCA y contenedor | Base de vulnerabilidades curada, análisis de dependencias transitivas, rutas de remediación (versión mínima que corrige) y escaneo de imágenes en un mismo CLI | `npm audit`, Trivy, Dependabot, OWASP Dependency-Check |
| **Docker** | Empaquetado | Artefacto inmutable y portable: el mismo binario pasa por CI, el registro y producción | Buildpacks, Podman |
| **Kubernetes** | Orquestación | Despliegue declarativo, autorreparación (probes), *rolling updates* sin caída y control de recursos | Docker Swarm, ECS, Nomad |
| **Prometheus** | Métricas | Modelo *pull* con descubrimiento automático de Pods mediante anotaciones, PromQL y reglas de alerta. Estándar *de facto* en ecosistemas cloud-native (proyecto graduado de la CNCF) | Datadog, InfluxDB |
| **Grafana** | Visualización y alertas | Dashboards como código (JSON provisionado), alertas unificadas y datasource Prometheus nativo | Kibana, Chronograf |

**Por qué dos orquestadores (Actions y Jenkins)**: la guía lo exige, y además la división tiene sentido arquitectónico. La CI es *stateless*, se ejecuta en cada cambio y no necesita secretos del entorno productivo, así que encaja en la nube del SCM. La CD necesita credenciales del registro y del clúster, así que conviene ejecutarla en infraestructura controlada por la organización.

## 5. Integración de la seguridad

La seguridad se aplica en varias capas (*defense in depth*) y lo antes posible (*shift-left*):

| Capa | Control | Dónde |
|---|---|---|
| Código | SAST con SonarQube, ESLint, `x-powered-by` deshabilitado, manejador de errores que no filtra trazas | CI y Jenkins, `app.js` |
| Dependencias | SCA con Snyk; `npm ci` con *lockfile* para builds deterministas | CI |
| Imagen | Multi-stage (sin herramientas de build ni devDependencies), `apk upgrade`, usuario no-root, Snyk container | `Dockerfile`, CI y Jenkins |
| Pipeline | Secretos en GitHub Secrets o Jenkins Credentials, `permissions: read`, `--password-stdin` | `ci.yml`, `Jenkinsfile` |
| Ejecución | `runAsNonRoot`, `readOnlyRootFilesystem`, `drop: [ALL]`, `allowPrivilegeEscalation: false`, `seccompProfile: RuntimeDefault`, límites de recursos | `k8s/deployment.yaml` |

Los resultados, la clasificación de severidades y las recomendaciones están en [`INFORME_SEGURIDAD.md`](INFORME_SEGURIDAD.md).

## 6. Monitoreo y alertas

### 6.1 Métricas expuestas por la aplicación

| Métrica | Tipo | Uso |
|---|---|---|
| `up` | (Prometheus) | Disponibilidad de cada target / Pod |
| `http_requests_total{method,route,status_code}` | Counter | Tráfico y tasa de errores |
| `http_request_duration_seconds` | Histogram | Latencia p95 por ruta |
| `process_cpu_seconds_total` | Counter | Uso de CPU (`rate`) |
| `process_resident_memory_bytes` | Gauge | Memoria residente |
| `nodejs_heap_size_used_bytes`, `nodejs_eventloop_lag_p99_seconds` | Gauge | Salud del runtime Node.js |

La etiqueta `route` usa la ruta declarada en Express (`/api/items`) y no la URL cruda. Así se evita la explosión de cardinalidad, un error frecuente en la instrumentación.

### 6.2 Scraping (`monitoring/prometheus.yml`)

| Job | Target | Escenario |
|---|---|---|
| `prometheus` | `localhost:9090` | Auto-monitoreo |
| `devops-u3-app-local` | `app:3000` | App en docker compose |
| `devops-u3-app-k8s` | `host.docker.internal:30080` | App en Kubernetes vía NodePort |
| `kubernetes-pods` | Descubrimiento automático | Prometheus dentro del clúster: raspa cada Pod anotado con `prometheus.io/scrape: "true"` |

### 6.3 Dashboard de Grafana (`devops-u3-dashboard`)

Se provisiona automáticamente al arrancar Grafana (carpeta **DevOps U3**). Incluye:

1. **Estado de la aplicación (`up`)**: UP o DOWN por target.
2. **Instancias / Pods activos**: número de réplicas que sirven métricas.
3. **Peticiones totales (1 h)** y **% de errores 5xx**.
4. **Tasa de peticiones HTTP**: `rate(http_requests_total[1m])` por ruta y código.
5. **Latencia p95** por ruta.
6. **Uso de CPU**: `rate(process_cpu_seconds_total[1m])`, con línea de umbral en el límite del Pod (0,25 cores).
7. **Memoria residente y heap**: `process_resident_memory_bytes`, con línea en 200 MB.
8. **Event loop lag p99**.

### 6.4 Alertas

| Alerta | Motor | Condición | Severidad |
|---|---|---|---|
| `HighMemoryUsageAlert` | Grafana | RSS > 200 MB durante 1 min | warning |
| `InstanceDownAlert` | Grafana | `up < 1` durante 1 min | critical |
| `HighMemoryUsage`, `InstanceDown`, `HighErrorRate` | Prometheus | Equivalentes, más errores 5xx > 5 % | warning / critical |

El umbral de 200 MB se eligió frente al límite de 256 Mi del Pod: deja cerca de un 20 % de margen para actuar antes de un `OOMKilled`.

> Nota: si Kubernetes no está activo, el job `devops-u3-app-k8s` aparece DOWN e `InstanceDownAlert` pasa a *Firing*. Sirve como evidencia de que la alerta funciona.

## 7. Evidencias

> Instrucciones: reemplace cada marcador por la captura correspondiente (`![Figura N](evidencias/figN.png)`) guardada en `docs/evidencias/`.

### 7.1 Repositorio
**[INSERTAR CAPTURA AQUÍ: página principal del repositorio en GitHub con la estructura de carpetas y el badge de CI en verde]**
*Figura 1. Estructura del repositorio DevOPS_ARQ_USAB: código fuente (`app/`), pipelines (`ci.yml`, `Jenkinsfile`), manifiestos (`k8s/`), monitoreo (`monitoring/`) y documentación (`docs/`).*

### 7.2 Integración continua (GitHub Actions)
**[INSERTAR CAPTURA AQUÍ: pestaña Actions con una ejecución exitosa de "CI - Build, Test & Security" mostrando todos los pasos en verde]**
*Figura 2. Ejecución del pipeline de CI disparada por `push` a `main`: lint, pruebas con cobertura, SonarQube, Snyk, build de imagen y smoke test.*

**[INSERTAR CAPTURA AQUÍ: Job Summary del workflow con la tabla de resumen y la sección de artefactos (coverage-report, snyk-reports)]**
*Figura 3. Resumen del job y artefactos publicados: reporte de cobertura y reportes JSON de Snyk.*

**[INSERTAR CAPTURA AQUÍ: pull request con el check de CI ejecutado]**
*Figura 4. Validación automática en un pull request de `develop` a `main`. El check bloquea el merge si falla.*

### 7.3 Entrega continua (Jenkins)
**[INSERTAR CAPTURA AQUÍ: Stage View del job en Jenkins con las etapas 1 a 6 en verde]**
*Figura 5. Pipeline declarativo de Jenkins: clonación, pruebas, SonarQube, build de imagen, auditoría Snyk, publicación en DockerHub y despliegue en Kubernetes.*

**[INSERTAR CAPTURA AQUÍ: Console Output de la etapa 6 con `rollout status ... successfully rolled out` y el listado de pods]**
*Figura 6. Despliegue completado: el Deployment `devops-u3-app` alcanza 2/2 réplicas listas con la imagen `:BUILD_NUMBER`.*

**[INSERTAR CAPTURA AQUÍ: repositorio en DockerHub con los tags publicados]**
*Figura 7. Imagen publicada en DockerHub con etiqueta inmutable por build y `latest`.*

### 7.4 Kubernetes
**[INSERTAR CAPTURA AQUÍ: salida de `kubectl get deploy,pods,svc -l app=devops-u3-app -o wide`]**
*Figura 8. Recursos desplegados: Deployment con 2 Pods `Running` y Service `NodePort` 80:30080.*

**[INSERTAR CAPTURA AQUÍ: navegador o `curl` contra `http://localhost:30080/` y `/health`]**
*Figura 9. La aplicación responde a través del Service NodePort.*

### 7.5 Seguridad
**[INSERTAR CAPTURA AQUÍ: dashboard del proyecto en SonarQube/SonarCloud con Quality Gate, bugs, vulnerabilidades, hotspots y cobertura]**
*Figura 10. Resultado del análisis estático: estado del Quality Gate y métricas de fiabilidad, seguridad, mantenibilidad y cobertura (~85 %).*

**[INSERTAR CAPTURA AQUÍ: proyecto en Snyk (app.snyk.io) o log del paso Snyk con el resumen de dependencias analizadas]**
*Figura 11. Análisis de composición (SCA): vulnerabilidades por severidad en dependencias directas y transitivas.*

**[INSERTAR CAPTURA AQUÍ: resultado de `snyk container test` sobre la imagen]**
*Figura 12. Análisis de la imagen de contenedor: vulnerabilidades del sistema base `node:20-alpine`.*

### 7.6 Monitoreo
**[INSERTAR CAPTURA AQUÍ: Prometheus > Status > Targets con los jobs en estado UP]**
*Figura 13. Targets de Prometheus: auto-monitoreo, app en docker compose y app en Kubernetes con estado UP.*

**[INSERTAR CAPTURA AQUÍ: dashboard "DevOps U3 - devops-u3-app" en Grafana con tráfico generado]**
*Figura 14. Dashboard de Grafana: estado de la aplicación, Pods activos, tasa de peticiones, latencia p95, CPU y memoria.*

**[INSERTAR CAPTURA AQUÍ: Grafana > Alerting > Alert rules con HighMemoryUsageAlert e InstanceDownAlert]**
*Figura 15. Reglas de alerta provisionadas como código. Se muestra el estado Normal o Firing de cada una.*

**[INSERTAR CAPTURA AQUÍ: salida de `./scripts/verify-lab.sh` con todos los chequeos en verde]**
*Figura 16. Verificación automatizada del laboratorio: todos los servicios responden HTTP 200.*

## 8. Reflexión sobre eficiencia operativa

### 8.1 Impacto en las métricas DORA

Las cuatro métricas clave del programa DORA (DevOps Research and Assessment) sirven de marco para valorar qué aporta este pipeline frente a un proceso manual:

| Métrica DORA | Proceso manual típico | Con este pipeline | Mecanismo |
|---|---|---|---|
| **Lead time for changes** (del commit a producción) | Horas o días: build local, pruebas manuales, ventana de despliegue | Minutos: CI en ~2-4 min más CD automatizada | Automatización de punta a punta, caché de npm, imagen multi-stage ligera |
| **Deployment frequency** | Semanal o mensual, por el costo y el riesgo de cada despliegue | Bajo demanda, varias veces al día | El despliegue es un botón (o un merge) reproducible; *rolling update* sin caída |
| **Change failure rate** | Alto: errores detectados en producción | Menor: los defectos se detectan en CI | Lint, pruebas, smoke test de la imagen, SAST y SCA antes del push; *readiness probe* que evita enviar tráfico a Pods no listos |
| **Time to restore (MTTR)** | Alto: se detecta por quejas de usuarios y el diagnóstico es manual | Bajo: detección en ~1 min y *rollback* inmediato | Alertas de Grafana y Prometheus, dashboard con contexto, `kubectl rollout undo` hacia un tag inmutable, *liveness probe* que reinicia Pods colgados |

### 8.2 Seguridad *shift-left*: costo de corrección

Corregir una vulnerabilidad cuesta menos cuanto antes se detecta. En este pipeline una dependencia vulnerable se identifica en el PR (Snyk en CI), antes de que exista una imagen publicada. Un *code smell* o un *hotspot* aparece en SonarQube en el mismo ciclo de revisión. Durante el laboratorio, las propias pruebas automatizadas detectaron un defecto real: el endpoint `/metrics` fijaba el `Content-Type` antes de obtener las métricas, y ante un fallo respondía 500 con un cuerpo malformado. Se corrigió antes del primer commit. Esto ilustra el valor de las pruebas como red de seguridad.

Integrar la seguridad tiene un costo: más tiempo de pipeline, gestión de tokens y falsos positivos. La decisión de que Snyk sea **informativo** (`continue-on-error` en CI, UNSTABLE en Jenkins) es deliberada: evita la fatiga de alertas mientras el equipo establece una línea base. La evolución natural es convertir los hallazgos `high` y `critical` en bloqueantes, y exigir el Quality Gate de SonarQube como check obligatorio del PR.

### 8.3 Observabilidad como habilitador

El monitoreo cierra el ciclo DevOps: sin métricas, la velocidad de entrega solo aumenta el riesgo. Las decisiones de instrumentación tienen efecto directo en la operación:
- Las **requests/limits** de Kubernetes (100m/128Mi → 250m/256Mi) y los umbrales del dashboard están alineados. El operador ve en el mismo panel el consumo y el techo que provocaría *throttling* u OOM.
- **`up` y la tasa de 5xx** son indicadores cercanos a los SLI de disponibilidad. Son la base para definir SLO y presupuestos de error en una siguiente fase (enfoque SRE).
- **Todo es código**: datasource, dashboard y alertas se provisionan desde el repositorio. Un entorno nuevo nace observable sin configuración manual, se elimina la deriva entre entornos y los cambios de monitoreo pasan por *code review* como cualquier otro cambio.

### 8.4 Limitaciones y trabajo futuro
- **GitOps *pull*** con Argo CD en lugar de `kubectl apply` desde Jenkins: elimina la necesidad de que el CD tenga credenciales del clúster.
- **kube-prometheus-stack (Helm)** para obtener `kube-state-metrics` (estado de Pods, reinicios) y node-exporter.
- **Alertmanager** con notificaciones a Slack o correo, y *runbooks* enlazados a cada alerta.
- **Firmado de imágenes** (Cosign) y **SBOM** para reforzar la cadena de suministro (SLSA).
- **Despliegues progresivos** (canary o blue-green) gobernados por métricas.
- Extensión hacia **MLOps**: los mismos principios (versionado, pruebas, despliegue y monitoreo automatizados) aplicados a datos y modelos, con monitoreo adicional de *drift*.

## 9. Conclusiones

El laboratorio demuestra que CI/CD, seguridad y observabilidad son partes de un mismo sistema socio-técnico. La automatización reduce el *lead time* y aumenta la frecuencia de despliegue. Los controles *shift-left* reducen la tasa de fallos de cambio sin frenar al equipo. El monitoreo con alertas reduce el tiempo de recuperación. Tratar pipelines, infraestructura y dashboards como código vuelve la plataforma reproducible, auditable y evolutiva, condiciones necesarias para escalar las prácticas DevOps hacia contextos más exigentes como MLOps.

## 10. Referencias

- Forsgren, N., Humble, J., & Kim, G. (2018). *Accelerate: The science of lean software and DevOps*. IT Revolution Press.
- Humble, J., & Farley, D. (2010). *Continuous delivery: Reliable software releases through build, test, and deployment automation*. Addison-Wesley Professional.
- Beyer, B., Jones, C., Petoff, J., & Murphy, N. R. (2016). *Site reliability engineering: How Google runs production systems*. O'Reilly Media.
- GitHub. (s. f.). *GitHub Actions documentation*. https://docs.github.com/actions
- Jenkins. (s. f.). *Pipeline syntax*. https://www.jenkins.io/doc/book/pipeline/syntax/
- SonarSource. (s. f.). *SonarQube documentation*. https://docs.sonarsource.com/
- Snyk. (s. f.). *Snyk documentation*. https://docs.snyk.io/
- Prometheus. (s. f.). *Prometheus documentation*. https://prometheus.io/docs/
- Grafana Labs. (s. f.). *Provision Grafana*. https://grafana.com/docs/grafana/latest/administration/provisioning/
- Kubernetes. (s. f.). *Configure liveness, readiness and startup probes*. https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/
