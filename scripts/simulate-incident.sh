#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# simulate-incident.sh - Simulación controlada del incidente INC-001
# (fuga de memoria en /api/items -> OOMKilled en Kubernetes) para la
# Actividad 2 de la Unidad 3 (post-mortem DevOps -> MLOps).
#
# Uso (desde la raíz del repositorio, en Git Bash):
#   ./scripts/simulate-incident.sh preflight            Verifica clúster, app, Prometheus y Grafana
#   ./scripts/simulate-incident.sh monitor [seg]        Terminal 1: memoria/reinicios por Pod (CSV + eventos)
#   ./scripts/simulate-incident.sh load [req_por_seg]   Terminal 2: tráfico sostenido a /api/items (Ctrl+C para parar)
#   ./scripts/simulate-incident.sh mark TAG "texto"     Registra un hito manual en la línea de tiempo
#        TAGs sugeridos: DEPLOY ALERT_PENDING ALERT_FIRING MITIGATION RECOVERED FIX NOTE
#   ./scripts/simulate-incident.sh snapshot nombre      Guarda estado del clúster en un .txt (evidencia en texto)
#   ./scripts/simulate-incident.sh rollback             Mitigación: kubectl rollout undo + snapshot
#   ./scripts/simulate-incident.sh report               Línea de tiempo y métricas (MTTD, MTTR)
#   ./scripts/simulate-incident.sh reset                Borra los registros para repetir la simulación
#
# Variables opcionales:
#   K8S_URL (http://localhost:30080)  PROM_URL (http://localhost:9090)
#   GRAFANA_URL (http://localhost:3001)  K8S_NAMESPACE (default)
#   OUT_DIR (docs/evidencias/actividad2/logs)
# -----------------------------------------------------------------------------
set -uo pipefail

K8S_URL="${K8S_URL:-http://localhost:30080}"
PROM_URL="${PROM_URL:-http://localhost:9090}"
GRAFANA_URL="${GRAFANA_URL:-http://localhost:3001}"
NS="${K8S_NAMESPACE:-default}"
APP_LABEL="app=devops-u3-app"
DEPLOY="deployment/devops-u3-app"
OUT_DIR="${OUT_DIR:-docs/evidencias/actividad2/logs}"
EVENTS="$OUT_DIR/events.log"        # epoch|hora local|TAG|detalle
TIMELINE="$OUT_DIR/timeline.csv"    # muestras periódicas por Pod
LOADLOG="$OUT_DIR/load.log"

mkdir -p "$OUT_DIR"

if [ -t 1 ]; then G='\033[0;32m'; R='\033[0;31m'; Y='\033[0;33m'; B='\033[1m'; N='\033[0m'; else G=''; R=''; Y=''; B=''; N=''; fi

now_epoch() { date +%s; }
now_human() { date '+%Y-%m-%d %H:%M:%S'; }

log_event() { # log_event TAG "detalle"
  local tag="$1"; shift
  printf '%s|%s|%s|%s\n' "$(now_epoch)" "$(now_human)" "$tag" "$*" >> "$EVENTS"
  printf "${B}[%s] %-14s${N} %s\n" "$(now_human)" "$tag" "$*"
}

k() { kubectl -n "$NS" "$@"; }

http_code() { curl -s -o /dev/null -m 3 -w '%{http_code}' "$1" 2>/dev/null || echo 000; }

pods() { k get pods -l "$APP_LABEL" -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null; }

# Memoria residente (MiB) leída DENTRO de cada Pod: evita la mezcla de series
# que produce raspar a través del Service NodePort.
pod_rss_mib() {
  local raw
  raw="$(k exec "$1" -- wget -qO- -T 2 http://127.0.0.1:3000/metrics 2>/dev/null \
        | awk '/^process_resident_memory_bytes/ {print $2}')"
  if [ -n "$raw" ]; then awk -v b="$raw" 'BEGIN { printf "%.1f", b/1048576 }'; else echo "N/A"; fi
}

pod_field() { # pod_field POD jsonpath
  k get pod "$1" -o jsonpath="$2" 2>/dev/null
}

# --------------------------------------------------------------------------- #
cmd_preflight() {
  echo -e "${B}Verificación previa del entorno (INC-001)${N}"
  local fail=0
  for bin in kubectl curl awk; do
    if command -v "$bin" >/dev/null; then echo -e "  ${G}✔${N} $bin disponible"; else echo -e "  ${R}✘${N} falta $bin"; fail=1; fi
  done
  if kubectl cluster-info >/dev/null 2>&1; then
    echo -e "  ${G}✔${N} clúster accesible (contexto: $(kubectl config current-context))"
  else
    echo -e "  ${R}✘${N} no hay clúster Kubernetes accesible (Docker Desktop > Settings > Kubernetes)"; fail=1
  fi
  if k get "$DEPLOY" >/dev/null 2>&1; then
    echo -e "  ${G}✔${N} $DEPLOY existe: $(k get "$DEPLOY" -o jsonpath='{.status.readyReplicas}/{.spec.replicas}') réplicas listas"
    echo "      imagen: $(k get "$DEPLOY" -o jsonpath='{.spec.template.spec.containers[0].image}')"
    echo "      límite de memoria: $(k get "$DEPLOY" -o jsonpath='{.spec.template.spec.containers[0].resources.limits.memory}')"
  else
    echo -e "  ${R}✘${N} no existe $DEPLOY en el namespace $NS"; fail=1
  fi
  local c
  c="$(http_code "$K8S_URL/")";       [ "$c" = 200 ] && echo -e "  ${G}✔${N} app vía NodePort ($K8S_URL) HTTP $c" || { echo -e "  ${R}✘${N} app vía NodePort HTTP $c"; fail=1; }
  c="$(http_code "$PROM_URL/-/ready")"; [ "$c" = 200 ] && echo -e "  ${G}✔${N} Prometheus HTTP $c" || echo -e "  ${Y}!${N} Prometheus HTTP $c (levante monitoring/docker-compose.lab.yml)"
  c="$(http_code "$GRAFANA_URL/api/health")"; [ "$c" = 200 ] && echo -e "  ${G}✔${N} Grafana HTTP $c" || echo -e "  ${Y}!${N} Grafana HTTP $c"
  local first; first="$(pods | head -1)"
  if [ -n "$first" ]; then
    echo "  memoria actual de $first: $(pod_rss_mib "$first") MiB"
  fi
  echo "  versión servida: $(curl -s -m 3 "$K8S_URL/" | sed -n 's/.*"version":"\([^"]*\)".*/\1/p')"
  [ $fail -eq 0 ] && echo -e "${G}Entorno listo.${N}" || { echo -e "${R}Corrija los puntos marcados con ✘ antes de seguir.${N}"; return 1; }
}

cmd_monitor() {
  local interval="${1:-10}"
  [ -f "$TIMELINE" ] || echo "epoch,hora,pod,rss_mib,restarts,ready,last_reason,last_exit_code,health_http,items_http,version" > "$TIMELINE"
  declare -A prev_restarts=()
  local prev_health=""
  log_event NOTE "Monitor iniciado (cada ${interval}s)"
  echo "Ctrl+C para detener. Registro: $TIMELINE"
  while true; do
    local e h health items ver
    e="$(now_epoch)"; h="$(now_human)"
    health="$(http_code "$K8S_URL/health")"
    items="$(http_code "$K8S_URL/api/items?probe=monitor")"
    ver="$(curl -s -m 3 "$K8S_URL/" | sed -n 's/.*"version":"\([^"]*\)".*/\1/p')"
    printf "\n${B}%s${N}  /health=%s  /api/items=%s  versión=%s\n" "$h" "$health" "$items" "${ver:-?}"
    printf "  %-38s %9s %9s %6s %-12s %s\n" POD "RSS(MiB)" REINICIOS READY "ÚLTIMO" "EXIT"
    for p in $(pods); do
      local rss rs ready reason exitc
      rss="$(pod_rss_mib "$p")"
      rs="$(pod_field "$p" '{.status.containerStatuses[0].restartCount}')"; rs="${rs:-0}"
      ready="$(pod_field "$p" '{.status.containerStatuses[0].ready}')"
      reason="$(pod_field "$p" '{.status.containerStatuses[0].lastState.terminated.reason}')"
      exitc="$(pod_field "$p" '{.status.containerStatuses[0].lastState.terminated.exitCode}')"
      local color="$N"
      if [ "$rss" != "N/A" ]; then
        awk -v r="$rss" 'BEGIN{exit !(r>200)}' && color="$R" || { awk -v r="$rss" 'BEGIN{exit !(r>150)}' && color="$Y"; }
      fi
      printf "  %-38s ${color}%9s${N} %9s %6s %-12s %s\n" "$p" "$rss" "$rs" "${ready:-?}" "${reason:--}" "${exitc:--}"
      echo "$e,$h,$p,$rss,$rs,${ready:-},${reason:-},${exitc:-},$health,$items,${ver:-}" >> "$TIMELINE"
      # Detección automática de hitos
      if [ -n "${prev_restarts[$p]:-}" ] && [ "$rs" -gt "${prev_restarts[$p]}" ]; then
        log_event RESTART "$p reinició (restarts=$rs, motivo=${reason:-desconocido}, exit=${exitc:-?})"
        [ "$reason" = "OOMKilled" ] && log_event OOMKILLED "$p terminado por el kernel al superar el límite de memoria"
      fi
      prev_restarts[$p]="$rs"
    done
    if [ -n "$prev_health" ] && [ "$health" != "$prev_health" ]; then
      log_event HEALTH "/health cambió de $prev_health a $health"
    fi
    prev_health="$health"
    sleep "$interval"
  done
}

cmd_load() {
  local rate="${1:-5}"
  local pause; pause="$(awk -v r="$rate" 'BEGIN { printf "%.3f", 1/r }')"
  log_event LOAD_START "Tráfico sostenido a /api/items (~${rate} req/s)"
  trap 'log_event LOAD_STOP "Tráfico detenido"; exit 0' INT TERM
  local ok=0 ko=0 t0 tmp="$LOADLOG.$$.tmp"; t0="$(now_epoch)"   # un temporal por proceso: permite varias cargas en paralelo
  while true; do
    ( c="$(http_code "$K8S_URL/api/items")"; echo "$c" >> "$tmp" ) &
    sleep "$pause"
    if [ $(( $(now_epoch) - t0 )) -ge 10 ]; then
      wait
      if [ -f "$tmp" ]; then
        ok="$(grep -c '^200$' "$tmp" || true)"
        ko="$(grep -vc '^200$' "$tmp" || true)"
        rm -f "$tmp"
      fi
      printf '%s [carga %s] ok=%s errores=%s\n' "$(now_human)" "$$" "$ok" "$ko" | tee -a "$LOADLOG"
      t0="$(now_epoch)"
    fi
  done
}

cmd_mark() {
  [ $# -ge 1 ] || { echo "Uso: mark TAG \"texto\""; return 1; }
  local tag="$1"; shift
  log_event "$tag" "${*:-}"
}

cmd_snapshot() {
  local name="${1:-estado}"
  local f; f="$OUT_DIR/$(date +%Y%m%d-%H%M%S)-${name}.txt"
  {
    echo "=== Snapshot '$name' - $(now_human) ==="
    echo; echo "--- kubectl get deploy,rs,pods,svc ---"; k get deploy,rs,pods,svc -l "$APP_LABEL" -o wide 2>&1
    echo; echo "--- kubectl rollout history ---"; k rollout history "$DEPLOY" 2>&1
    echo; echo "--- Imagen desplegada ---"; k get "$DEPLOY" -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}' 2>&1
    for p in $(pods); do
      echo; echo "--- describe pod $p (estado y eventos) ---"
      k describe pod "$p" 2>&1 | sed -n '/^Containers:/,/^Conditions:/p;/^Events:/,$p'
    done
    echo; echo "--- Eventos recientes del namespace ---"; k get events --sort-by=.lastTimestamp 2>&1 | tail -25
    echo; echo "--- Alertas activas en Prometheus ---"; curl -s -m 5 "$PROM_URL/api/v1/alerts" 2>&1
    echo
  } > "$f"
  echo "Snapshot guardado en $f"
}

cmd_rollback() {
  log_event MITIGATION "kubectl rollout undo $DEPLOY"
  k rollout undo "$DEPLOY"
  k rollout status "$DEPLOY" --timeout=180s && log_event RECOVERED "Rollout de la versión anterior completado" \
                                            || log_event NOTE "rollout status no terminó en 180s"
  k rollout history "$DEPLOY"
  cmd_snapshot despues-rollback
}

cmd_report() {
  [ -f "$EVENTS" ] || { echo "No hay eventos registrados aún ($EVENTS)."; return 1; }
  echo -e "${B}Línea de tiempo INC-001${N}"
  awk -F'|' '{ printf "  %s  %-14s %s\n", $2, $3, $4 }' "$EVENTS"
  first() { awk -F'|' -v t="$1" '$3==t {print $1; exit}' "$EVENTS"; }
  local dep alert oom mit rec
  dep="$(first DEPLOY)"; alert="$(first ALERT_FIRING)"; [ -z "$alert" ] && alert="$(first ALERT_PENDING)"
  oom="$(first OOMKILLED)"; mit="$(first MITIGATION)"; rec="$(first RECOVERED)"
  dur() { [ -n "$1" ] && [ -n "$2" ] && awk -v s=$(( $2 - $1 )) 'BEGIN { printf "%dm %02ds", s/60, s%60 }' || echo "n/d"; }
  echo; echo -e "${B}Métricas${N}"
  echo "  Despliegue -> primera alerta (MTTD):      $(dur "$dep" "$alert")"
  echo "  Despliegue -> primer OOMKilled:           $(dur "$dep" "$oom")"
  echo "  Primera alerta -> mitigación (reacción):  $(dur "$alert" "$mit")"
  echo "  Primera alerta -> recuperado (MTTR):      $(dur "$alert" "$rec")"
  echo "  Duración total del impacto (OOM -> rec.): $(dur "$oom" "$rec")"
  if [ -f "$TIMELINE" ]; then
    echo; echo -e "${B}Memoria máxima observada por Pod${N}"
    awk -F, 'NR>1 && $4!="N/A" { if ($4+0 > max[$3]) max[$3]=$4+0 } END { for (p in max) printf "  %-38s %.1f MiB\n", p, max[p] }' "$TIMELINE"
    echo "  Reinicios máximos: $(awk -F, 'NR>1 { if ($5+0>m) m=$5+0 } END { print m+0 }' "$TIMELINE")"
  fi
}

cmd_reset() {
  rm -f "$EVENTS" "$TIMELINE" "$LOADLOG" "$LOADLOG".*.tmp
  echo "Registros borrados en $OUT_DIR (los snapshots .txt se conservan)."
}

case "${1:-}" in
  preflight) shift; cmd_preflight "$@" ;;
  monitor)   shift; cmd_monitor "$@" ;;
  load)      shift; cmd_load "$@" ;;
  mark)      shift; cmd_mark "$@" ;;
  snapshot)  shift; cmd_snapshot "$@" ;;
  rollback)  shift; cmd_rollback "$@" ;;
  report)    shift; cmd_report "$@" ;;
  reset)     shift; cmd_reset "$@" ;;
  *) sed -n '2,24p' "$0"; exit 1 ;;
esac
