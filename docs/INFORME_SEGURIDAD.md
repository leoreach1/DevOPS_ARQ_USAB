# Informe de seguridad · devops-u3-api

| | |
|---|---|
| **Proyecto** | DevOPS_ARQ_USAB · `devops-u3-api` v1.0.0 |
| **Herramientas** | SonarQube/SonarCloud (SAST) · Snyk (SCA de dependencias y contenedor) · `npm audit` (línea base) |
| **Alcance** | `app/src`, `app/package.json` / `package-lock.json`, imagen `devops-u3-app` (`node:20-alpine`), manifiestos `k8s/` |
| **Fecha del análisis** | 06/12/2026 |
| **Ejecución CI de referencia** | [Pull request #3 `Dev` → `main`](https://github.com/leoreach1/DevOPS_ARQ_USAB/actions/runs/47604666111) y [push a `main` tras el merge](https://github.com/leoreach1/DevOPS_ARQ_USAB/actions/runs/47605049137), ambas exitosas · Jenkins `devops-u3` build #4 (imagen `leoreach1/devops-u3-app:4`) |

---

## 1. Resumen ejecutivo

| Indicador | Resultado |
|---|---|
| Vulnerabilidades en dependencias de **producción** | **0** (línea base `npm audit`, 79 paquetes) · Snyk: **0** (72 dependencias analizadas dentro de la imagen, sin rutas vulnerables) |
| Vulnerabilidades en dependencias de **desarrollo** | 22 paquetes afectados, severidad **moderada**, todas originadas en un único aviso (`glob`, GHSA-c6wh-w8c3-cv3g) |
| Quality Gate SonarQube | **Passed** en el pull request #3 (*Sonar way*). En `main` figura *Not computed* por ser su primer análisis |
| Bugs / Vulnerabilidades / Security Hotspots (Sonar) | **0 / 0 / 0** · calificación A en fiabilidad, seguridad y mantenibilidad |
| Cobertura de pruebas | 85,4 % de líneas y 83,3 % de ramas (Jest, 8 pruebas); 85,2 % global en SonarQube Cloud |
| Imagen de contenedor (Snyk container) | Imagen base `node:20-alpine`: **1 crítica / 10 altas / 3 medias / 42 bajas** (56). Además, el `npm` que trae la imagen (`npm@10.8.2`) arrastra 39 vulnerabilidades (2 críticas, 37 altas) |
| **Riesgo global** | **Medio**: el código propio y sus dependencias están limpios, pero la imagen desplegada hereda vulnerabilidades críticas y altas del runtime Node.js 20 y del `npm` incluido en la imagen base. Se corrigen cambiando de imagen base y quitando `npm` de la imagen final (R10 y R11) |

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

Resultados de SonarQube Cloud sobre `main` (85 líneas de código, análisis del 06/12/2026; Figuras 4b y 10 del documento técnico). Jenkins ejecuta el mismo análisis contra el SonarQube local en la etapa 2.1, que terminó correctamente en el build #4.

| Dimensión | Calificación | Hallazgos | Observación |
|---|---|---|---|
| Fiabilidad (bugs) | **A** | 0 | |
| Seguridad (vulnerabilidades) | **A** | 0 | |
| Security Hotspots revisados | 100 % | 0 | No se detectaron hotspots |
| Mantenibilidad (code smells) | **A** | 0 | Deuda técnica: 0 min |
| Duplicación | — | 0,0 % | Sobre 133 líneas |
| Cobertura | — | 85,2 % | 48 líneas por cubrir. Local: 85,4 % líneas / 83,3 % ramas |
| Riesgos de dependencias (Sonar SCA) | **B** | 7 | Coinciden con los avisos de devDependencies descritos en la sección 4.1, que no viajan en la imagen |

**Quality Gate:** *Passed* en el pull request #3: 0 issues nuevos, 0 hotspots, 85,2 % de cobertura y 0,0 % de duplicación en el código nuevo.

**Controles preventivos aplicados en el código** (reducen hallazgos típicos de SAST):

| Riesgo | Control implementado | Archivo |
|---|---|---|
| Divulgación de tecnología (cabecera `X-Powered-By`) | `app.disable('x-powered-by')`, verificado por una prueba | `app/src/app.js` |
| Filtrado de trazas o errores internos al cliente | Manejador de errores centralizado que responde `500` genérico; probado con fallo inducido | `app/src/app.js` |
| Rutas no controladas | Manejador 404 JSON explícito | `app/src/app.js` |
| Cardinalidad no acotada en métricas (DoS del sistema de monitoreo) | Etiqueta `route` basada en la ruta declarada, no en la URL | `app/src/app.js` |
| Inyección vía datos de usuario | La API no procesa entrada del usuario ni accede a sistemas externos | — |

**Hallazgos que se esperaban y no aparecieron:** SonarQube Cloud no marcó como hotspot la ausencia de cabeceras de seguridad HTTP ni el servidor sin TLS. Aun así, se mantienen como mejoras: cabeceras con `helmet` (R3) y TLS terminado en el Ingress o el balanceador de Kubernetes.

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
Snyk analiza las dependencias de la aplicación en dos puntos: el paso **Snyk - dependencias (SCA)** de GitHub Actions (`--file=app/package.json`, umbral *high*) y el análisis de la imagen, que revisa los `node_modules` que realmente se despliegan (Figura 11).

| Proyecto analizado | Dependencias | Críticas | Altas | Medias | Bajas | Resultado |
|---|---|---|---|---|---|---|
| `devops-u3-api` (dependencias de producción dentro de la imagen) | 72 | 0 | 0 | 0 | 0 | *Tested 72 dependencies for known issues, no vulnerable paths found* |

| ID Snyk | Paquete | Severidad | Introducido por | Versión que corrige | Estado |
|---|---|---|---|---|---|
| — | — | — | — | — | Sin hallazgos en las dependencias de la aplicación |

> Las vulnerabilidades de `npm` que aparecen en el mismo reporte no pertenecen a las dependencias del proyecto: vienen con la imagen base y se analizan en la sección 5.

## 5. Resultados del análisis de contenedor: Snyk

Fuentes: paso **Snyk - imagen de contenedor** de GitHub Actions (imagen `devops-u3-app:ci`) y etapa 4 de Jenkins, build #4 (`snyk-container-report.json` sobre `leoreach1/devops-u3-app:4`). Las dos fuentes coinciden. Ver Figuras 12a y 12b del documento técnico.

**5.1 Imagen base (sistema operativo y runtime)**

| Imagen base | Paquetes SO | Críticas | Altas | Medias | Bajas | Imagen base recomendada por Snyk |
|---|---|---|---|---|---|---|
| `node:20-alpine` (Alpine Linux 3.23) | 18 | 1 | 10 | 3 | 42 | `node:26.13.1-alpine`: 14 vulnerabilidades, todas bajas |

Con el umbral *high*, Snyk reporta 10 hallazgos, todos en el binario `node@20.20.2` e introducidos por la capa base (*Introduced by your base image*):

| Severidad | Vulnerabilidad (ejemplos) | Versiones que corrigen |
|---|---|---|
| Crítica (1) | Use After Free (SNYK-UPSTREAM-NODE-22469231) | Node.js 22.23.5, 24.22.3 y 26.13.1 |
| Alta (9) | Reachable Assertion, Use After Free, Improper Authentication, Improper Certificate Validation, NULL Pointer Dereference, Missing Release of Memory, Allocation of Resources Without Limits | Las mismas |

**5.2 `npm` incluido en la imagen base**

La imagen `node:20-alpine` trae instalado `npm@10.8.2` en `/usr/local/lib/node_modules`. La aplicación no lo usa en tiempo de ejecución (arranca con `node src/app.js`), pero sus dependencias quedan en la imagen:

| Paquete vulnerable | Críticas | Altas | Corrige en |
|---|---|---|---|
| `tar@6.2.1` | 0 | 20 | 7.5.x |
| `brace-expansion@2.0.1` | 0 | 6 | 2.0.3 |
| `cross-spawn@7.0.3` | 2 | 1 | 7.1.1 |
| `minimatch@9.0.5` | 0 | 3 | Versiones parcheadas de cada rama |
| `postcss-selector-parser@6.1.0` | 0 | 2 | 6.1.6 |
| `glob@10.4.2`, `http-cache-semantics@4.1.1`, `pacote@18.0.6`, `sigstore@2.3.1`, `@sigstore/verify@1.2.1` | 0 | 5 | Varias |
| **Total** (188 dependencias analizadas) | **2** | **37** | Snyk: *Upgrade npm@10.8.2 to npm@11.6.4* |

**Explotabilidad:** baja en este despliegue. `npm` no se ejecuta en el contenedor, el proceso corre como usuario sin privilegios, el sistema de archivos es de solo lectura y no tiene capabilities. Las vulnerabilidades del binario `node` sí afectan al proceso en ejecución, por eso R10 es prioritaria.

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
| R10 | **Alta** | **Actualizar la imagen base de Node.js** | Bajo | Cambiar `node:20-alpine` por `node:26-alpine` en las dos etapas del `Dockerfile`. Es la LTS activa y la opción que recomienda Snyk: deja 14 vulnerabilidades, todas bajas. Si se prefiere un salto menor, `node:24-alpine` (LTS en mantenimiento) también corrige las 11 críticas y altas a partir de la 24.22.3. Ejecutar las pruebas y el smoke test del CI para validar el cambio de versión mayor |
| R11 | **Alta** | **Quitar `npm` de la imagen final** | Bajo | En la etapa `runtime` del `Dockerfile`, añadir `RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx`. Elimina las 39 vulnerabilidades de la sección 5.2 y reduce el tamaño de la imagen |
| R9 | Baja | **Gestión de secretos** | Medio | Migrar credenciales de Jenkins a un *vault* (HashiCorp Vault o un gestor de la nube) con rotación periódica |

## 8. Conclusión

El código propio está limpio: SonarQube Cloud reporta 0 bugs, 0 vulnerabilidades, 0 hotspots y calificación A en todas las dimensiones, con el Quality Gate aprobado. Las 72 dependencias de producción tampoco tienen vulnerabilidades conocidas. Los avisos moderados de desarrollo no viajan en la imagen.

El riesgo está en la **imagen base**. `node:20-alpine` aporta 1 vulnerabilidad crítica y 10 altas en el runtime de Node.js, y su `npm` incluido suma 39 más. Este hallazgo muestra el valor del análisis de contenedor: sin él, la línea base de `npm audit` habría dado una falsa sensación de seguridad. La corrección es barata (R10 y R11) y el propio pipeline la validaría en la siguiente ejecución.

Los controles de SAST, SCA y contenedor se ejecutan automáticamente en cada cambio, en GitHub Actions y en Jenkins, y dejan reportes trazables como artefactos. Las prioridades siguientes son: actualizar la imagen base (R10, R11), pasar de un modelo **informativo** a uno **preventivo** (R2, R4) y reforzar la cadena de suministro (R7).
