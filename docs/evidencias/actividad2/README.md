# Evidencias · Actividad 2 (INC-001)

Capturas de la simulación del incidente, con los nombres definidos en
[`docs/ACTIVIDAD2_GUIA_SIMULACION_INCIDENTE.md`](../../ACTIVIDAD2_GUIA_SIMULACION_INCIDENTE.md)
(`a2-01-preflight.png` … `a2-27-report-mttd-mttr.png`).

La subcarpeta `logs/` la llena `scripts/simulate-incident.sh`:

| Archivo | Contenido |
|---|---|
| `events.log` | Línea de tiempo: `epoch|hora|TAG|detalle` (hitos manuales y automáticos) |
| `timeline.csv` | Muestras cada 10 s por Pod: memoria, reinicios, motivo de terminación, códigos HTTP |
| `load.log` | Peticiones exitosas y fallidas cada 10 s durante la carga |
| `*-linea-base.txt`, `*-durante-incidente.txt`, `*-despues-rollback.txt` | Estado del clúster en cada fase |
| `report.txt` | Resumen final con MTTD y MTTR |
