#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# verify-lab.sh - Verifica en segundos que todo el laboratorio U3 responde.
# Uso:   ./scripts/verify-lab.sh
# Variables opcionales (valores por defecto entre paréntesis):
#   APP_URL (http://localhost:3000)  JENKINS_URL (http://localhost:8080)
#   SONAR_URL (http://localhost:9000) PROM_URL (http://localhost:9090)
#   GRAFANA_URL (http://localhost:3001) K8S_URL (http://localhost:30080)
#   K8S_NAMESPACE (default)
# Código de salida: 0 si todo está OK, 1 si algún chequeo falla.
# -----------------------------------------------------------------------------
set -uo pipefail

APP_URL="${APP_URL:-http://localhost:3000}"
JENKINS_URL="${JENKINS_URL:-http://localhost:8080}"
SONAR_URL="${SONAR_URL:-http://localhost:9000}"
PROM_URL="${PROM_URL:-http://localhost:9090}"
GRAFANA_URL="${GRAFANA_URL:-http://localhost:3001}"
K8S_URL="${K8S_URL:-http://localhost:30080}"
K8S_NAMESPACE="${K8S_NAMESPACE:-default}"

if [ -t 1 ]; then G='\033[0;32m'; R='\033[0;31m'; Y='\033[0;33m'; B='\033[1m'; N='\033[0m'; else G=''; R=''; Y=''; B=''; N=''; fi

PASS=0; FAIL=0; WARN=0
ok()   { printf "  ${G}✔${N} %-34s %s\n" "$1" "$2"; PASS=$((PASS+1)); }
ko()   { printf "  ${R}✘${N} %-34s %s\n" "$1" "$2"; FAIL=$((FAIL+1)); }
warn() { printf "  ${Y}!${N} %-34s %s\n" "$1" "$2"; WARN=$((WARN+1)); }

command -v curl >/dev/null || { echo "Se requiere curl"; exit 1; }

# check_http <nombre> <url> [patrón esperado en el cuerpo]
check_http() {
  local name="$1" url="$2" pattern="${3:-}" body code
  body="$(curl -s -m 8 -w $'\n%{http_code}' "$url" 2>/dev/null)"
  code="${body##*$'\n'}"; body="${body%$'\n'*}"
  if [ "$code" = "200" ]; then
    if [ -n "$pattern" ] && ! grep -q -- "$pattern" <<<"$body"; then
      ko "$name" "HTTP 200 pero falta '$pattern' ($url)"
    else
      ok "$name" "HTTP 200 ($url)"
    fi
  else
    ko "$name" "HTTP ${code:-000} ($url)"
  fi
}

printf "\n${B}== Aplicación (docker compose) ==${N}\n"
check_http "App /"            "$APP_URL/"          '"status":"running"'
check_http "App /health"      "$APP_URL/health"    '"UP"'
check_http "App /api/items"   "$APP_URL/api/items" '"items"'
check_http "App /metrics"     "$APP_URL/metrics"   'http_requests_total'

printf "\n${B}== CI/CD y seguridad ==${N}\n"
check_http "Jenkins /login"   "$JENKINS_URL/login"
sonar_status="$(curl -s -m 8 "$SONAR_URL/api/system/status" 2>/dev/null)"
if grep -q '"status":"UP"' <<<"$sonar_status"; then
  ok "SonarQube /api/system/status" "UP ($SONAR_URL)"
elif grep -q '"status":"STARTING"' <<<"$sonar_status"; then
  warn "SonarQube /api/system/status" "Arrancando... reintente en 1-2 minutos"
else
  ko "SonarQube /api/system/status" "Sin respuesta ($SONAR_URL)"
fi

printf "\n${B}== Observabilidad ==${N}\n"
check_http "Prometheus /-/healthy" "$PROM_URL/-/healthy"
targets="$(curl -s -m 8 "$PROM_URL/api/v1/targets?state=active" 2>/dev/null)"
if grep -q '"job":"devops-u3-app-local"' <<<"$targets" && grep -q '"health":"up"' <<<"$targets"; then
  ok "Prometheus scrapea la app" "target devops-u3-app-local UP"
else
  ko "Prometheus scrapea la app" "revise $PROM_URL/targets"
fi
check_http "Grafana /api/health" "$GRAFANA_URL/api/health" '"database"'
dash="$(curl -s -m 8 -u admin:admin123 "$GRAFANA_URL/api/dashboards/uid/devops-u3-dashboard" 2>/dev/null)"
if grep -q '"uid":"devops-u3-dashboard"' <<<"$dash"; then ok "Grafana dashboard provisionado" "devops-u3-dashboard"; else ko "Grafana dashboard provisionado" "no encontrado"; fi
rules="$(curl -s -m 8 -u admin:admin123 "$GRAFANA_URL/api/v1/provisioning/alert-rules" 2>/dev/null)"
if grep -q 'HighMemoryUsageAlert' <<<"$rules"; then ok "Grafana alerta provisionada" "HighMemoryUsageAlert"; else ko "Grafana alerta provisionada" "no encontrada"; fi

printf "\n${B}== Kubernetes ==${N}\n"
if command -v kubectl >/dev/null && kubectl cluster-info >/dev/null 2>&1; then
  ready="$(kubectl -n "$K8S_NAMESPACE" get deploy devops-u3-app -o jsonpath='{.status.readyReplicas}/{.spec.replicas}' 2>/dev/null)"
  if [ -n "$ready" ] && [ "${ready%%/*}" = "${ready##*/}" ]; then
    ok "Deployment devops-u3-app" "réplicas listas $ready"
  else
    ko "Deployment devops-u3-app" "réplicas listas ${ready:-0/?}"
  fi
  kubectl -n "$K8S_NAMESPACE" get pods -l app=devops-u3-app --no-headers 2>/dev/null | sed 's/^/      /'
  check_http "Service NodePort /health" "$K8S_URL/health" '"UP"'
else
  warn "Kubernetes" "kubectl no disponible o sin clúster activo (omitido)"
fi

printf "\n${B}Resultado:${N} ${G}%d OK${N}, ${R}%d fallidos${N}, ${Y}%d advertencias${N}\n\n" "$PASS" "$FAIL" "$WARN"
[ "$FAIL" -eq 0 ]
