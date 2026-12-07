# Actividad 2 · Guía paso a paso: simulación del incidente INC-001

**Incidente:** una fuga de memoria introducida en `/api/items` pasa todo el
pipeline CI/CD (GitHub Actions → Jenkins → Kubernetes), el despliegue termina
en verde y, bajo tráfico sostenido, los Pods superan el límite de `256Mi` y
Kubernetes los termina (`OOMKilled`). Durante la degradación `/health` sigue
respondiendo `UP`. Se mitiga con `kubectl rollout undo`.

**Duración estimada:** 60–90 minutos (el incidente en sí toma unos 15 minutos).

**Cómo usar esta guía:** cada paso marcado con 📸 es una captura. Guárdela en
`docs/evidencias/actividad2/` **con el nombre exacto indicado** (por ejemplo
`a2-01-preflight.png`). No hace falta pegarlas en el chat: cuando termine,
avise y se leen directamente desde esa carpeta junto con los registros que
genera el script (`docs/evidencias/actividad2/logs/`).

---

## Qué hay preparado en el repositorio

| Elemento | Dónde | Para qué |
|---|---|---|
| Rama `incident/memory-leak` | Git (local, aún sin subir) | Contiene **solo** el commit que introduce la fuga (versión `1.1.0`) |
| Script de simulación | [`scripts/simulate-incident.sh`](../scripts/simulate-incident.sh) | Mide memoria y reinicios **por Pod**, genera carga, registra la línea de tiempo y calcula MTTD/MTTR |
| Carpeta de evidencias | [`docs/evidencias/actividad2/`](evidencias/actividad2/) | Capturas `a2-XX-*.png` y registros del script |

**El commit "culpable"** (`app/src/app.js` en la rama del incidente) agrega una
"auditoría de peticiones" que guarda en un arreglo sin límite un `Buffer` de
100 KB por cada petición a `/api/items`. Las pruebas unitarias pasan porque
hacen una sola petición; la fuga solo aparece con tráfico sostenido.

### Tiempos esperados (5 req/s repartidas entre 2 Pods)

| Hito | Memoria por Pod | Tiempo aproximado desde que empieza la carga |
|---|---|---|
| Línea base | ~62 MiB | 0 min |
| Alerta *Pending* (umbral 200 MiB) | > 200 MiB | ~9–10 min |
| Alerta *Firing* (Prometheus `for: 2m`, Grafana `for: 1m`) | ~230 MiB | ~11–12 min |
| `OOMKilled` (límite 256Mi) | 256 MiB | ~13–14 min |

> Si la memoria sube demasiado rápido y teme no alcanzar las capturas, detenga
> la carga (Ctrl+C en la terminal 2): la memoria **no baja** (la fuga retiene
> los datos), así que puede tomar las capturas con calma y reanudarla después.

---

## Fase 0 · Preparación (10 min)

Abra **tres terminales Git Bash** en VS Code (Terminal → New Terminal → perfil
*Git Bash*), todas en la raíz del repositorio. Se llamarán **T1**, **T2** y **T3**.

1. Docker Desktop abierto, con Kubernetes en verde.
2. Laboratorio de monitoreo levantado:
   ```bash
   docker compose -f monitoring/docker-compose.lab.yml up -d
   ```
3. Verificación del entorno (T3):
   ```bash
   ./scripts/simulate-incident.sh reset
   ./scripts/simulate-incident.sh preflight
   ```
   Debe terminar en **"Entorno listo."**, con versión servida `1.0.0`.

   📸 **`a2-01-preflight.png`**: la salida completa de `preflight`.

---

## Fase 1 · Línea base: el sistema sano (10 min)

1. Grafana (<http://localhost:3001>) → dashboard **DevOps U3**, rango *Last 30 minutes*.

   📸 **`a2-02-grafana-linea-base.png`**: dashboard con la memoria estable (~60 MiB).

2. Prometheus → <http://localhost:9090/alerts>: todas las reglas en *Inactive*.

   📸 **`a2-03-prometheus-alertas-inactivas.png`**

3. Historial de despliegues (T3):
   ```bash
   kubectl rollout history deployment/devops-u3-app
   ./scripts/simulate-incident.sh snapshot linea-base
   ```
   📸 **`a2-04-rollout-history-base.png`**: muestra la revisión `Jenkins build #4`.

---

## Fase 2 · El cambio entra por CI (10 min)

1. Subir primero `Dev` (trae esta guía y el script) y luego la rama del
   incidente (T3). En ese orden, el PR muestra **solo** el commit de la fuga:
   ```bash
   git push origin Dev
   git push -u origin incident/memory-leak
   ```
2. En GitHub, crear un **pull request** `incident/memory-leak` → `Dev`.
   Título sugerido: *feat: auditoría de peticiones en memoria para /api/items*.
   **No lo fusione**: solo sirve para que corra GitHub Actions.
3. Esperar a que el check **CI - Build, Test & Security** termine en verde.

   📸 **`a2-05-pr-ci-verde.png`**: el PR con el check en verde (la fuga pasó la CI).

4. Pestaña **Files changed** del PR.

   📸 **`a2-06-diff-commit-culpable.png`**: el diff de `app/src/app.js`
   donde se ve el arreglo `requestAudit` y el `Buffer.alloc`.

5. (Opcional, muy útil) En la pestaña **Checks**, abra el paso *Snyk -
   dependencias* o el resumen del job, donde aparece `continue-on-error`
   o el aviso de análisis omitido.

   📸 **`a2-07-ci-gates-no-bloqueantes.png`**

---

## Fase 3 · Jenkins despliega el cambio en Kubernetes (10 min)

1. Jenkins (<http://localhost:8080>) → su job de pipeline → **Configure** →
   *Pipeline* → **Branch Specifier**: cambiar `*/Dev` por
   `*/incident/memory-leak` → **Save**.

   📸 **`a2-08-jenkins-branch-incidente.png`**

2. **Build with Parameters** (mismos valores de siempre: `DOCKERHUB_USER=leoreach1`,
   `DEPLOY_TO_K8S` marcado) → **Build**.
3. Cuando termine, en T3 registre el hito, **usando el número de build real**:
   ```bash
   ./scripts/simulate-incident.sh mark DEPLOY "Jenkins build #5 desplegó v1.1.0 (incident/memory-leak)"
   ```
   📸 **`a2-09-jenkins-build-verde.png`**: *Stage View* con todas las etapas
   en verde o amarillo (UNSTABLE = gate de Sonar/Snyk que no bloqueó).

   📸 **`a2-10-jenkins-rollout-ok.png`**: final del *Console Output* con
   `deployment "devops-u3-app" successfully rolled out`.

4. Confirmar la nueva versión (T3):
   ```bash
   curl -s http://localhost:30080/ ; echo
   kubectl rollout history deployment/devops-u3-app
   ```
   📸 **`a2-11-version-1.1.0-desplegada.png`**: `"version":"1.1.0"` y la nueva revisión en el historial.

---

## Fase 4 · El incidente (15–20 min)

1. **T1**: iniciar el monitor (muestra cada 10 s la memoria de cada Pod,
   reinicios y último motivo de terminación):
   ```bash
   ./scripts/simulate-incident.sh monitor
   ```
2. **T2**: iniciar el tráfico sostenido:
   ```bash
   ./scripts/simulate-incident.sh load 5
   ```
   📸 **`a2-12-monitor-inicio-carga.png`**: T1 y T2 recién iniciados (memoria ~60 MiB).

3. Esperar unos 5 minutos. Grafana, panel de memoria (rango *Last 15 minutes*).

   📸 **`a2-13-grafana-memoria-subiendo.png`**

   > La línea puede verse en "zigzag": Prometheus raspa a través del Service
   > NodePort y cada lectura cae en un Pod distinto. **No es un error de la
   > simulación, es un hallazgo del post-mortem** (falta descubrimiento por Pod).
   > Las cifras exactas por Pod las registra T1.

4. Cuando la memoria pase de 200 MiB, en <http://localhost:9090/alerts>
   `HighMemoryUsage` pasa a **Pending** (amarillo):
   ```bash
   ./scripts/simulate-incident.sh mark ALERT_PENDING "Prometheus HighMemoryUsage en Pending"
   ```
   📸 **`a2-14-prometheus-alerta-pending.png`**

5. **Captura clave**: mientras la memoria está por encima de 200 MiB, en T3:
   ```bash
   curl -s -w '  HTTP %{http_code}\n' http://localhost:30080/health
   ```
   📸 **`a2-15-health-up-con-memoria-critica.png`**: T1 con la memoria en
   rojo y T3 con `{"status":"UP"}  HTTP 200` en la misma captura.

6. Cuando la alerta pase a **Firing** (rojo):
   ```bash
   ./scripts/simulate-incident.sh mark ALERT_FIRING "Prometheus HighMemoryUsage en Firing"
   ```
   📸 **`a2-16-prometheus-alerta-firing.png`**

   📸 **`a2-17-grafana-alerta-firing.png`**: Grafana → *Alerting* → *Alert
   rules* → carpeta *DevOps U3*, `HighMemoryUsageAlert` en *Firing*.

7. Al llegar a ~256 MiB, Kubernetes mata los contenedores. T1 mostrará
   `REINICIOS` aumentando y `ÚLTIMO = OOMKilled`, y registrará solo los hitos
   `RESTART` y `OOMKILLED`. T2 mostrará `errores` > 0.

   📸 **`a2-18-monitor-oomkilled.png`**: T1 y T2 en ese momento.

8. Evidencia de Kubernetes (T3; use el nombre real de un Pod que haya reiniciado):
   ```bash
   kubectl get pods -l app=devops-u3-app
   kubectl describe pod <nombre-del-pod> | grep -A6 "Last State"
   ./scripts/simulate-incident.sh snapshot durante-incidente
   ```
   📸 **`a2-19-kubectl-oomkilled-137.png`**: `Reason: OOMKilled`,
   `Exit Code: 137` y la columna `RESTARTS`.

9. Deje que ocurra **al menos un segundo ciclo** de reinicio (unos 3–4 min
   más) para evidenciar que el problema se repite: reiniciar no lo arregla.
   Si `InstanceDown` se dispara en Prometheus:

   📸 **`a2-20-instance-down.png`** (opcional)

---

## Fase 5 · Mitigación: rollback (5–10 min)

**Mantenga la carga encendida en T2**: así se demuestra que la versión anterior
aguanta el mismo tráfico.

1. T3:
   ```bash
   ./scripts/simulate-incident.sh rollback
   ```
   El script registra `MITIGATION`, ejecuta `kubectl rollout undo`, espera el
   rollout, registra `RECOVERED` y guarda un snapshot.

   📸 **`a2-21-rollback.png`**: la salida completa, con el historial que vuelve a `Jenkins build #4`.

2. Esperar 3–5 minutos con la carga activa. T1 debe mostrar versión `1.0.0`,
   memoria estable (~60–70 MiB) y sin nuevos reinicios.

   📸 **`a2-22-monitor-estable-post-rollback.png`**

3. Grafana, rango *Last 30 minutes*: la curva completa (subida, caídas por OOM, recuperación).

   📸 **`a2-23-grafana-curva-completa.png`**: **la captura más importante del informe.**

4. Prometheus `/alerts` de nuevo en *Inactive* (puede tardar un par de minutos).

   📸 **`a2-24-alertas-resueltas.png`**

5. Detener la carga (Ctrl+C en T2) y el monitor (Ctrl+C en T1).

---

## Fase 6 · Corrección y cierre (10 min)

1. Revertir el commit en la rama del incidente (T3):
   ```bash
   git checkout incident/memory-leak
   git revert --no-edit HEAD
   git push
   ./scripts/simulate-incident.sh mark FIX "git revert del commit de la fuga en incident/memory-leak"
   git checkout Dev
   ```
2. En GitHub, **cerrar el PR sin fusionar** con un comentario: *"Revertido por
   INC-001, ver post-mortem."*

   📸 **`a2-25-pr-cerrado-revert.png`**

3. Jenkins → **Configure** → volver a poner Branch Specifier en `*/Dev` →
   **Save** → **Build with Parameters**. Esto vuelve a publicar una imagen sana
   también como `:latest` (el build del incidente la había sobrescrito, otro
   hallazgo para el post-mortem).
   ```bash
   ./scripts/simulate-incident.sh mark NOTE "Jenkins build #6 desde Dev restablece la imagen latest"
   ```
   📸 **`a2-26-jenkins-build-restauracion.png`**

4. Reporte final (T3):
   ```bash
   ./scripts/simulate-incident.sh report | tee docs/evidencias/actividad2/logs/report.txt
   ```
   📸 **`a2-27-report-mttd-mttr.png`**

---

## Al terminar: qué necesito para redactar el informe

Avise en el chat cuando tenga:

- [ ] Las capturas `a2-01` … `a2-27` en `docs/evidencias/actividad2/` (las opcionales pueden faltar).
- [ ] La carpeta `docs/evidencias/actividad2/logs/` con `events.log`,
      `timeline.csv`, `load.log`, `report.txt` y los snapshots `.txt`
      (el script la llena solo).
- [ ] Los números reales de build de Jenkins (incidente y restauración).
- [ ] Cualquier cosa que haya salido distinto a lo descrito (también es material del post-mortem).

Con eso se redacta el informe (≤ 1.000 palabras): el post-mortem sin culpas con
línea de tiempo real y MTTD/MTTR medidos, la comparación DevOps vs. MLOps, el
mapa conceptual DevOps → MLOps (no requiere capturas suyas) y las referencias
en APA.

---

## Problemas frecuentes

| Síntoma | Causa | Solución |
|---|---|---|
| `preflight` marca ✘ en el clúster | Kubernetes de Docker Desktop apagado | Settings → Kubernetes → *Enable* y esperar el ícono verde |
| Grafana muestra `devops-u3-app-k8s` en **DOWN** o `curl localhost:30080` no responde | El Kubernetes de Docker Desktop (nodo `desktop-control-plane`) no publica el NodePort en Windows | `kubectl expose deployment devops-u3-app --name devops-u3-lb --type LoadBalancer --port 30080 --target-port 3000`; al terminar: `kubectl delete svc devops-u3-lb` |
| La memoria no sube | La carga no llega a `/api/items` o sigue la versión `1.0.0` | Revisar T2 (`ok=` > 0) y `curl -s localhost:30080/` |
| La memoria sube muy rápido | Más tráfico del previsto | `load 2` en lugar de `load 5` |
| Jenkins: `Couldn't find any revision to build` | La rama no se subió o hay un error en el nombre | `git push -u origin incident/memory-leak` y revisar `*/incident/memory-leak` |
| `RSS = N/A` en T1 | El Pod se está reiniciando en ese instante | Normal durante el OOM; se recupera en la siguiente muestra |
| `rollout undo` vuelve a una revisión inesperada | Hubo despliegues intermedios | `kubectl rollout undo deployment/devops-u3-app --to-revision=<N>` con la revisión de `Jenkins build #4` |
