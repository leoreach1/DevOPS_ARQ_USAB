# Informe de seguridad · devops-u3-api

| | |
|---|---|
| **Proyecto** | DevOPS_ARQ_USAB · `devops-u3-api` v1.0.0 |
| **Herramientas** | SonarQube/SonarCloud (SAST) · Snyk (SCA de dependencias y contenedor) · `npm audit` (línea base) |
| **Alcance** | `app/src`, `app/package.json` / `package-lock.json`, imagen `devops-u3-app` (`node:20-alpine`), manifiestos `k8s/` |
| **Fecha del análisis** | _[dd/mm/aaaa]_ |
| **Ejecución CI de referencia** | _[enlace a la ejecución de GitHub Actions]_ |

---

## 1. Resumen ejecutivo

| Indicador | Resultado |
|---|---|
| Vulnerabilidades en dependencias de **producción** | **0** (línea base `npm audit`, 79 paquetes) · Snyk: _[completar]_ |
| Vulnerabilidades en dependencias de **desarrollo** | 22 paquetes afectados, severidad **moderada**, todas originadas en un único aviso (`glob`, GHSA-c6wh-w8c3-cv3g) |
| Quality Gate SonarQube | _[Passed / Failed]_ |
| Bugs / Vulnerabilidades / Security Hotspots (Sonar) | _[n] / [n] / [n]_ |
| Cobertura de pruebas | 85,4 % de líneas (Jest, 8 pruebas) |
| Imagen de contenedor (Snyk container) | _[n críticas / n altas / n medias / n bajas]_ |
| **Riesgo global** | **Bajo**: ninguna vulnerabilidad alcanza el artefacto desplegado; los hallazgos se concentran en herramientas de desarrollo que no viajan en la imagen |

## 2. Metodología

| Tipo | Herramienta | Momento del pipeline | Configuración |
|---|---|---|---|
| SAST | SonarQube / SonarCloud | CI (GitHub Actions) y Jenkins (etapa 2.1) | `sonar-project.properties`, cobertura desde `app/coverage/lcov.info`, Quality Gate *Sonar way* |
| SCA | Snyk CLI (`snyk/actions/node`) | CI | `--file=app/package.json --severity-threshold=high`, salida JSON |
| Contenedor | Snyk (`snyk/actions/docker`, `snyk container test`) | CI y Jenkins (etapa 4) | `--file=Dockerfile --severity-threshold=high` |
| Línea base | `npm audit` | Local, previo al primer commit | `npm audit` y `npm audit --omit=dev` |

**Escala de severidad** (CVSS v3 / Snyk):

| Severidad | CVSS | Política en este pipeline |
|---|---|---|
| Crítica | 9,0 – 10,0 | Corregir antes del despliegue (se recomienda bloquear) |
| Alta | 7,0 – 8,9 | Corregir en el sprint en curso; umbral de reporte de Snyk |
| Media | 4,0 – 6,9 | Planificar en el backlog con fecha |
| Baja | 0,1 – 3,9 | Aceptar o corregir de forma oportunista |

## 3. Resultados SAST: SonarQube

> Complete con los valores del dashboard del proyecto (captura en la Figura 10 del documento técnico).

| Dimensión | Calificación | Hallazgos | Observación |
|---|---|---|---|
| Fiabilidad (bugs) | _[A-E]_ | _[n]_ | |
| Seguridad (vulnerabilidades) | _[A-E]_ | _[n]_ | |
| Security Hotspots revisados | _[%]_ | _[n]_ | |
| Mantenibilidad (code smells) | _[A-E]_ | _[n]_ | Deuda técnica: _[min]_ |
| Duplicación | — | _[%]_ | |
| Cobertura | — | _[%]_ | Local: 85,4 % líneas / 83,3 % ramas |

**Controles preventivos aplicados en el código** (reducen hallazgos típicos de SAST):

| Riesgo | Control implementado | Archivo |
|---|---|---|
| Divulgación de tecnología (cabecera `X-Powered-By`) | `app.disable('x-powered-by')`, verificado por una prueba | `app/src/app.js` |
| Filtrado de trazas o errores internos al cliente | Manejador de errores centralizado que responde `500` genérico; probado con fallo inducido | `app/src/app.js` |
| Rutas no controladas | Manejador 404 JSON explícito | `app/src/app.js` |
| Cardinalidad no acotada en métricas (DoS del sistema de monitoreo) | Etiqueta `route` basada en la ruta declarada, no en la URL | `app/src/app.js` |
| Inyección vía datos de usuario | La API no procesa entrada del usuario ni accede a sistemas externos | — |

**Hallazgos esperables** a revisar en SonarQube:
- *Security hotspot*: Express sin cabeceras de seguridad HTTP (CSP, HSTS, etc.). Ver recomendación R3.
- *Security hotspot*: servidor HTTP sin TLS. Mitigado porque en Kubernetes la terminación TLS corresponde al Ingress o al balanceador. Marcar como *Safe* con esa justificación.

## 4. Resultados SCA: Snyk (dependencias)

### 4.1 Línea base verificada (`npm audit`, antes del primer commit)

| Ámbito | Paquetes | Críticas | Altas | Moderadas | Bajas |
|---|---|---|---|---|---|
| Producción (`express@4.22.3`, `prom-client@15.1.3` y transitivas) | 79 | 0 | 0 | 0 | 0 |
| Desarrollo (`jest`, `eslint`, `supertest` y transitivas) | 351 | 0 | 0 | 22 | 0 |

**Detalle del hallazgo de desarrollo**

| Campo | Valor |
|---|---|
| Paquete vulnerable | `glob@7.2.3` (transitivo) |
| Aviso | [GHSA-c6wh-w8c3-cv3g](https://github.com/advisories/GHSA-c6wh-w8c3-cv3g): un patrón `ignore` absoluto se omite cuando la ruta `root`/`cwd` contiene llaves |
| Rango afectado | `glob <= 14.0.5` |
| Rutas de introducción | `jest@29.7.0 → @jest/core → @jest/reporters / @jest/transform → … → glob` y `eslint@8.57.1 → file-entry-cache → flat-cache → rimraf@3 → glob` |
| Paquetes marcados | 22 (todos heredan el mismo aviso a través del árbol) |
| Explotabilidad en este proyecto | **Muy baja**: solo se ejecuta en máquinas de desarrollo o CI, sobre rutas controladas por el propio repositorio, y **no se incluye en la imagen** (`npm ci --omit=dev`) |

### 4.2 Resultados de Snyk en el pipeline
> Pegue aquí el resumen del paso **Snyk - dependencias (SCA)** o del artefacto `snyk-reports/snyk-deps-report.json` (Figura 11).

| ID Snyk | Paquete | Severidad | Introducido por | Versión que corrige | Estado |
|---|---|---|---|---|---|
| _[SNYK-JS-…]_ | | | | | _[Abierto / Corregido / Aceptado]_ |

## 5. Resultados del análisis de contenedor: Snyk

> Pegue el resumen del paso **Snyk - imagen de contenedor** o de la etapa 4 de Jenkins (`snyk-container-report.json`, Figura 12).

| Imagen base | Paquetes SO | Críticas | Altas | Medias | Bajas | Imagen base recomendada por Snyk |
|---|---|---|---|---|---|---|
| `node:20-alpine` | _[n]_ | _[n]_ | _[n]_ | _[n]_ | _[n]_ | _[sugerencia]_ |

**Endurecimiento aplicado a la imagen**: build multi-stage (sin compiladores, caché npm ni devDependencies), `apk upgrade --no-cache` para aplicar parches del sistema base, ejecución como usuario `node` (UID 1000), `HEALTHCHECK` y `.dockerignore` para no copiar `.git`, reportes ni secretos.

## 6. Configuración de Kubernetes (revisión manual)

| Control | Estado | Referencia |
|---|---|---|
| Contenedor no-root (`runAsNonRoot: true`, `runAsUser: 1000`) | ✅ | CIS Kubernetes Benchmark 5.2 |
| Sin escalada de privilegios (`allowPrivilegeEscalation: false`) | ✅ | Pod Security Standards *Restricted* |
| Capabilities eliminadas (`drop: [ALL]`) | ✅ | PSS *Restricted* |
| Sistema de archivos raíz de solo lectura | ✅ | Buenas prácticas NSA/CISA |
| Perfil seccomp `RuntimeDefault` | ✅ | PSS *Restricted* |
| Requests/limits de CPU y memoria | ✅ | Previene *noisy neighbour* y DoS |
| Probes de liveness/readiness | ✅ | Disponibilidad |
| NetworkPolicy | ⚠️ Pendiente | Ver R6 |
| Imagen referenciada por digest | ⚠️ Usa tag por build | Ver R7 |

## 7. Recomendaciones de remediación

| # | Prioridad | Recomendación | Esfuerzo | Acción concreta |
|---|---|---|---|---|
| R1 | Media | **Eliminar el aviso de `glob` en devDependencies** | Bajo | Migrar a `eslint@9` (*flat config*, elimina la ruta vía `rimraf@3`) y actualizar `jest` a una versión mayor que ya no dependa de `glob@7`. No forzar `glob` con `overrides`: las versiones corregidas cambian la API y romperían `jest@29`. Mientras tanto, documentarlo como riesgo aceptado, con fecha de revisión |
| R2 | Alta | **Hacer bloqueantes los hallazgos altos y críticos** una vez estabilizada la línea base | Bajo | Quitar `continue-on-error` del paso Snyk en `ci.yml` y cambiar `unstable(...)` por `error(...)` en la etapa 4 de Jenkins |
| R3 | Media | **Cabeceras de seguridad HTTP** | Bajo | Añadir `helmet` (`app.use(helmet())`) |
| R4 | Media | **Exigir el Quality Gate en los PR** | Bajo | Activar `sonar.qualitygate.wait=true` y una regla de *branch protection* sobre `main` que requiera el check de CI |
| R5 | Media | **Monitoreo continuo de nuevas CVE** | Bajo | `snyk monitor` en Jenkins tras el push y Dependabot o Snyk PRs automáticos |
| R6 | Media | **Segmentación de red** | Medio | `NetworkPolicy` que solo permita ingreso al puerto 3000 desde el Ingress y desde Prometheus |
| R7 | Baja | **Cadena de suministro** | Medio | Referenciar la imagen por digest (`@sha256:…`), firmarla con Cosign y generar SBOM (`snyk sbom` o Syft) |
| R8 | Baja | **Proteger `/metrics`** | Bajo | Exponer métricas en un puerto interno distinto o restringirlo mediante NetworkPolicy para no revelar información operativa |
| R9 | Baja | **Gestión de secretos** | Medio | Migrar credenciales de Jenkins a un *vault* (HashiCorp Vault o un gestor de la nube) con rotación periódica |

## 8. Conclusión

El artefacto que llega a producción no presenta vulnerabilidades conocidas en sus dependencias según la línea base. El único hallazgo (moderado) afecta exclusivamente a herramientas de desarrollo y no está presente en la imagen. Los controles de SAST, SCA y contenedor se ejecutan automáticamente en cada cambio y dejan reportes trazables como artefactos del pipeline. La prioridad siguiente es pasar de un modelo **informativo** a uno **preventivo** (R2, R4) y reforzar la cadena de suministro (R7).
