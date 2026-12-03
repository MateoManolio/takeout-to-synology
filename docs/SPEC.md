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

Antes de implementar la política `mux`:

1. Muxear 5 pares reales con MotionPhoto2.
2. Copiarlos a `/photo/prueba/` en el NAS.
3. Reindexar desde Synology Photos.
4. Verificar: ¿aparece el ícono de motion? ¿reproduce con audio?

- **Resultado positivo** → `mux` es el default.
- **Resultado negativo** → `mux` queda como opción experimental y el default pasa a `keep`.

*Estado: muxer validado localmente (XMP correcto). Falta la verificación en Synology.*

## 3. Pipeline

| Etapa | Entrada | Salida | Notas |
|---|---|---|---|
| **ingest** | `.zip` o carpeta `Takeout/` | árbol descomprimido | locale-agnóstico |
| **normalize** | medios + sidecars `.json` | EXIF con fecha/GPS | reutiliza gpth v3 o port propio |
| **media policy** | pares imagen+video | archivo único o par | `keep` / `mux` / `unmux` |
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

# Verificación posterior
t2s verify --manifest /destino/.t2s/manifest.jsonl --source ./takeout

# Crear álbumes en Synology (requiere credenciales)
t2s albums --manifest /destino/.t2s/manifest.jsonl \
           --url https://dsm.ejemplo.com --user admin
```

### Flags

| Flag | Default | Descripción |
|---|---|---|
| `--source` | — | carpeta con zips o con `Takeout/` |
| `--dest` | — | destino (`/photo/<user>` o `/home/Photos`) |
| `--motion-policy` | `keep` | `keep` \| `mux` \| `unmux` |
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

Manifiesto en **JSON Lines**, una línea por medio:

```json
{"sha256":"…","size":123456,"src":"Takeout/Google Photos/Photos from 2019/IMG_1.jpg",
 "taken_at":"2019-07-14T18:22:03Z","dest":"2019/07/IMG_1.jpg",
 "albums":["Vacaciones 2019"],"motion":{"policy":"mux","video_src":"…","video_sha256":"…"},
 "action":"imported","ts":"2026-12-03T12:00:00Z"}
```

`action` ∈ `imported` | `skipped-existing` | `error` | `motion-muxed` | `motion-kept`.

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

- Python 3.11+; imagen Docker `python:3.12-slim` + `exiftool` + `ffmpeg`.
- Sin dependencias de root salvo `chown` (documentado).
- Tests con `pytest` usando `fixtures/`.
- Logging estructurado (JSON opcional).
- Sin telemetría.

## 10. Decisiones (ADR)

**ADR-1 · Envolver gpth, no reimplementarlo.** gpth ya resuelve EXIF, fechas y álbumes; reescribirlo son meses. Se lo invoca como etapa y se parchea lo que falte (locales).

**ADR-2 · Distribución en Docker, no SPK.** Un paquete Synology exige toolchain y firma, y en Xpenology es frágil. Docker corre igual en cualquier NAS.

**ADR-3 · Copia única + manifiesto de álbumes.** Duplicar archivos por álbum ensucia la cronología de Photos (no deduplica). Se guarda una sola copia física y las pertenencias a álbumes en el manifiesto; los álbumes se crean por API. Si la API no está, `--album-mode folders`.

**ADR-4 · Deduplicar por hash, nunca por nombre.** Ya se observaron archivos con el mismo nombre y distinto tamaño (original vs editado). Deduplicar por nombre borra fotos legítimas.

## 11. Riesgos

| Riesgo | Impacto | Mitigación |
|---|---|---|
| Synology no reconoce los motion muxeos | Feature estrella cae | Experimento 0 antes de codificar |
| API `SYNO.Foto.*` cambia entre DSM | Álbumes fallan | Degradar a carpetas + aviso |
| Xpenology no soportado | Bugs raros | Probar en Docker y en DSM real |
| 30k+ archivos, RAM baja | OOM / lentitud | streaming, no cargar listas enteras |
| Nombres duplicados entre años | Colisiones en destino | prefijar año si hay colisión |
