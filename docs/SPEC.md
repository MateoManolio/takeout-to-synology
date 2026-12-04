# Especificación — takeout-to-synology

> Documento vivo. Define qué hace la herramienta, cómo se usa y qué decisiones ya están tomadas.

## 1. Objetivos

1. **No perder nada.** El resultado se verifica contra el origen con un manifiesto de hashes.
2. **Ser idempotente.** Correr dos veces no duplica ni rompe.
3. **Aceptar Takeout en cualquier idioma.**
4. **Resolver motion photos** (JPG/HEIC + MP4) de la mejor forma que Synology Photos entienda.
5. **Importar a Synology Photos** respetando sus restricciones (dos raíces, permisos, álbumes en base de datos).
6. **Funcionar sin la API no oficial.** Si falla, degradar a carpetas y avisar.

## No objetivos

- Reemplazar a `gpth` como parser de Takeout (se envuelve o se porta su lógica).
- Sincronización continua desde Google (la API de Photos no lo permite).
- Interfaz web en el MVP.

## 2. Experimento 0 (gate de la feature estrella)

**Hallazgo previo (2026-12-03):** Google Takeout **ya exporta los JPG como motion photos** (`MotionPhoto=1` + video embebido). El `.MP4` que viene al lado es una copia suelta del mismo video. No hay que muxear nada: hay que **evitar el duplicado**.

Experimento, entonces:

1. Copiar **solo los JPG** (sin sus `.MP4`) de 5 pares reales a `/photo/prueba/`.
2. Reindexar desde Synology Photos.
3. Verificar: ¿aparece el ícono de motion? ¿reproduce con audio?

- **Positivo** → `detect` (descartar el MP4 duplicado) es el default y no hace falta MotionPhoto2 para Takeout.
- **Negativo** → probar el mismo JPG muxeado por MotionPhoto2 (versión 2/3), y si tampoco, el default pasa a `keep`.

*Estado: RESUELTO — positivo (2026-12-03). Synology Photos reconoce los JPG motion embebidos del Takeout, verificado con pares reales en el NAS. `detect` confirmado como default. Las decisiones y el roadmap que siguen manda `docs/PLAN.md`.*

## 3. Pipeline

| Etapa | Entrada | Salida | Notas |
|---|---|---|---|
| **ingest** | `.zip` o carpeta `Takeout/` | árbol descomprimido | locale-agnóstico |
| **normalize** | medios + sidecars `.json` | EXIF/QuickTime con fecha, GPS y descripción | propio, vía `exiftool`; EXIF en hora local + offset, QuickTime en UTC |
| **media policy** | pares imagen+video | imagen motion + video archivado | `detect` (default: archiva/purga el MP4 duplicado en `<staging>/.t2s/duplicate-videos/`) / `keep` / `mux` (pendiente) |
| **dedupe** | medios normalizados | copia única + manifiesto | hash SHA-256 |
| **import** | copia única | destino en el NAS | rutas + `chown` |
| **verify** | manifiesto | reporte | conteos + hashes |

## 4. CLI (propuesta)

```bash
# Migración completa, sin tocar nada
t2s migrate --source ./takeout --dest /destino --dry-run

# Migración real
t2s migrate --source ./takeout --dest /destino --apply \
            --motion-policy mux --dedupe single-copy

# Pipeline completo para Docker / Container Manager
t2s pipeline --config t2s.toml --apply --deep --albums --wait 300

# Verificación posterior: destino vs manifiesto (y origen con --source)
t2s verify --dest /destino --source ./takeout --deep --report verify.json

# Crear álbumes en Synology (requiere `[synology]` en el config y las
# variables de entorno; ver `docs/SYNOLOGY-API.md`)
t2s albums --check
t2s albums --wait 300
t2s albums --apply --wait 300
```

### Flags de `albums`

| Flag | Default | Descripción |
|---|---|---|
| `--dest` | homes de `[[users]]` | Destino a procesar (repetible) |
| `--shared-root` | config `shared_root` | Raíz del espacio compartido |
| `--apply` / `--dry-run` | `dry-run` | Seguridad |
| `--wait` | `0` | Segundos de espera para la indexación |
| `--batch-size` | `100` | Fotos por llamada `add_item` |
| `--check` | — | Solo login y lectura (diagnóstico de API) |
| `--report` | — | Resumen JSON |

### Flags

| Flag | Default | Descripción |
|---|---|---|
| `--source` | — | carpeta con zips o con `Takeout/` |
| `--dest` | — | destino (`/photo/<user>` o `/home/Photos`) |
| `--motion-policy` | `detect` | `detect` (JPG con motion embebido → archiva el MP4 duplicado) \| `keep` \| `mux` (solo fuentes sin motion embebido) |
| `--dedupe` | `single-copy` | `single-copy` \| `album-copy` \| `none` |
| `--album-mode` | `manifest` | `manifest` (API después) \| `folders` |
| `--dry-run` / `--apply` | `dry-run` | seguridad |
| `--concurrency` | `4` | paralelismo de hash/copia |
| `--owner` | autodetectado | `uid:gid` para el destino |
| `--temp-dir` | `dest/.t2s/tmp` | espacio de trabajo |
| `--report` | `dest/.t2s/report.json` | salida del reporte |

## 5. Configuración

`t2s.toml` opcional, con las mismas claves que los flags. Prioridad: flags > env (`T2S_*`) > archivo > defaults.

## 6. Modelo de datos

Manifiesto en **JSON Lines** (`<dest>/.t2s/manifest.jsonl`), una línea por medio:

```json
{"v":1,"sha256":"…","size":123456,"src":"Takeout/Google Photos/Photos from 2019/IMG_1.jpg",
 "sourceUser":"mateo","sourceRoot":"/vol0/takeout/mateo","takenAt":"2019-07-14T18:22:03Z","dateSource":"sidecar",
 "dest":"2019/2019-07/IMG_1.jpg","destRoot":"/volume1/homes/mateo/Photos","destSize":234567,
 "destSha256":"…","albums":["Vacaciones 2019"],
 "occurrences":["Takeout/…/IMG_1.jpg","Takeout/…/Vacaciones 2019/IMG_1.jpg"],
 "motion":{"embedded":true},"action":"imported","ts":"2026-12-03T12:00:00Z"}
```

`action` ∈ `imported` | `skipped-existing` | `skipped-duplicate` | `skipped-motion-duplicate` | `error`.
`duplicateOf` (absoluto) aparece en las líneas `skipped-duplicate`.

## 7. Reporte

- Totales: medios en origen, importados, omitidos, errores.
- Fechas: sin fecha, `date-unknown`.
- Duplicados: colapsados por hash, y cuántos eran variantes (mismo nombre, distinto hash).
- Motion: pares encontrados, muxeos OK, fallos.
- Álbumes: cantidad y miembros (si `album-mode=manifest`).
- Tiempos por etapa y throughput.
- Lista de errores con ruta y motivo (máx. 500 en consola, completo en JSON).

## 8. Errores y reanudación

- Error por archivo: se registra y se continúa. Exit code `2` si hubo fallos.
- Reanudación: el manifiesto se escribe en modo append; al reiniciar se saltean los `sha256` ya importados.
- `EXDEV`: si origen y destino están en filesystems distintos, copiar (nunca `rename`).
- Temporal: se limpia al terminar; `--keep-temp` para depurar.

## 9. Requisitos no funcionales

- Dart 3.5+; binario estático (`dart compile exe`) e imagen Docker con `exiftool` (subprocess) y `ffmpeg`.
- Sin dependencias de root salvo `chown` (documentado).
- Tests con `dart test` sobre fixtures sintéticos commiteados (`fixtures-synth/`); los reales son para validación local.
- Logging estructurado (JSON opcional).
- Sin telemetría.

## 10. Decisiones (ADR)

**ADR-1 · Envolver gpth, no reimplementarlo. — REEMPLAZADO por ADR-6.** gpth ya resuelve EXIF, fechas y álbumes; reescribirlo son meses. Se lo invoca como etapa y se parchea lo que falte (locales).

**ADR-2 · Distribución en Docker, no SPK.** Un paquete Synology exige toolchain y firma, y en Xpenology es frágil. Docker corre igual en cualquier NAS.

**ADR-3 · Copia única + manifiesto de álbumes.** Duplicar archivos por álbum ensucia la cronología de Photos (no deduplica). Se guarda una sola copia física y las pertenencias a álbumes en el manifiesto; los álbumes se crean por API. Si la API no está, `--album-mode folders`.

**ADR-4 · Deduplicar por hash, nunca por nombre.** Ya se observaron archivos con el mismo nombre y distinto tamaño (original vs editado). Deduplicar por nombre borra fotos legítimas.

**ADR-5 · No muxear Takeout: ya viene muxeado.** Los JPG de Google Photos tienen el video embebido (`MotionPhoto=1`); el `.MP4` suelto es una copia. El default `detect` archiva ese video en `.t2s/duplicate-videos/` (o lo borra con `--purge`) para no duplicar en la cronología. MotionPhoto2 queda para fuentes que sí traen los medios separados (iCloud, exports manuales, Samsung). Confirmado por el Experimento 0 (2026-12-03, positivo): Synology Photos reproduce el motion del JPG embebido.

**ADR-6 · Pipeline propio en Dart.** gpth v3 es Dart y Apache-2.0, así que se portan sus algoritmos de parsing con atribución, pero la herramienta es propia para controlar configurabilidad, reanudación, multi-usuario y las features que gpth no cubre. Stack: Dart + `exiftool` vía subprocess. Licencia del proyecto: MIT. Ver `docs/PLAN.md` (D1–D2).

## 11. Riesgos

| Riesgo | Impacto | Mitigación |
|---|---|---|
| Synology no reconoce los motion muxeos | Feature estrella cae | Experimento 0 antes de codificar |
| API `SYNO.Foto.*` cambia entre DSM | Álbumes fallan | Degradar a carpetas + aviso |
| Xpenology no soportado | Bugs raros | Probar en Docker y en DSM real |
| 30k+ archivos, RAM baja | OOM / lentitud | streaming, no cargar listas enteras |
| Nombres duplicados entre años | Colisiones en destino | prefijar año si hay colisión |
