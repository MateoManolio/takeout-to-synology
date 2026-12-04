# PLAN — Implementación de takeout-to-synology

> Plan consolidado de la sesión de diseño del **2026-12-03**. Donde contradiga a
> `docs/SPEC.md`, manda este documento; SPEC se sincroniza en M1 (ver §11).
> El repo se publica como **open source en GitHub**: nada de datos personales commiteados,
> fixtures sintéticos, commits en gitmoji (ver §8).

## 1. Objetivo

Migrar bibliotecas de Google Photos (Google Takeout) a Synology Photos de forma
**verificable, reanudable e idempotente**. Caso real: familia de 6 cuentas (≈1,5 TB)
hacia un Xpenology con DSM 7.2. La herramienta tiene que servirle a cualquiera:
rutas configurables, políticas intercambiables y degradación elegante cuando algo falta.

## 2. Decisiones cerradas

| # | Decisión | Detalle |
|---|---|---|
| D1 | Stack: **Dart + exiftool** | Binario estático multiplataforma (`dart compile exe`) + imagen Docker con `exiftool`. exiftool vía subprocess para escribir EXIF/XMP (es lo que usa MotionPhoto2 internamente). Escribir EXIF desde cero en Dart queda descartado: es un proyecto en sí. |
| D2 | **Pipeline propio** | Portamos algoritmos de gpth (Apache-2.0, con atribución) y la lógica de mux de MotionPhoto2 (MIT). gpth deja de ser dependencia o envoltorio. Supersede el ADR-1 de SPEC. |
| D3 | Licencia **MIT** | Compatible con portar código Apache-2.0/MIT manteniendo notas de atribución. |
| D4 | Input: **zips → staging** | El programa descomprime él mismo los `takeout-*.zip` a un staging, con checkpoint por zip. Prioridad: reanudable > veloz. Interrumpir y volver a correr no repite trabajo. |
| D5 | **Experimento 0: POSITIVO** (2026-12-03) | Synology Photos **sí reconoce** los JPG motion embebidos del Takeout (verificado con pares reales en el NAS). `--motion-policy detect` confirmado como default: importar el JPG y archivar/purgar el `.MP4` duplicado. El mux (port de MotionPhoto2) queda P2, para fuentes no-Takeout (Samsung/iCloud sueltos). |
| D6 | Multi-usuario con **routing configurable** | Duplicados: detección automática por hash. Qué va a un lugar común: decisión humana vía `shared_albums` (§3). |
| D7 | **Semántica de fechas** | EXIF `DateTimeOriginal` con la hora local del `tz` configurado + `OffsetTimeOriginal`; QuickTime con el instante **UTC** (el átomo `mvhd` es UTC); `FileModifyDate` con offset explícito. Verificado con exiftool 13.55. |
| D8 | **Dedupe antes de normalizar** | La deduplicación usa el hash del archivo original; la copia canónica se normaliza en el destino. El manifiesto guarda el hash de origen y el tamaño del archivo destino para que el resume sea idempotente aunque exiftool cambie el hash de la copia. |
| D9 | **Video suelto del motion** | Con `detect`, el MP4 de un JPG con video embebido no se importa. El archivo se mueve a `<staging>/.t2s/duplicate-videos/` (`archive`), se borra (`purge`) o queda (`keep`) **solo con `--apply` y solo si el JPG canónico ya está en el destino**. El origen (`.zip`) nunca se toca. |
| D10 | **Credenciales por espacio** | Cada espacio personal se administra con su propio usuario DSM (`dsm_user` + `dsm_password_env`); el compartido con `[synology].username`. Si falta una contraseña o falla un login, ese espacio se saltea y el resto sigue. La API es no oficial y se valida con `albums --check`. |
| D11 | **Verificación** | El import registra `sourceRoot`, `destSize` y `destSha256` en el manifiesto. `verify` chequea existencia y tamaño (rápido) y hash (`--deep`), más la cobertura del origen contra `src`/`occurrences`. Las líneas `error` se consideran resueltas si el mismo `src` se importó después (el manifiesto es append-only). |
| D12 | **Modo pipeline y Container Manager** | `t2s pipeline` encadena ingest (por `zips` de cada cuenta) → migrate → verify → albums. La imagen se publica en GHCR (amd64/arm64) y hay un `compose.yaml` listo para Synology Container Manager: el contenedor corre una vez y, al reiniciarlo, retoma sin duplicar. |
| D13 | **Álbumes: API real y espacios** | Listar/crear/llenar usa `SYNO.Foto.Browse.Album` y `SYNO.Foto.Browse.NormalAlbum`; las respuestas traen `data.list`. El espacio compartido no expone API de álbumes (solo carpetas): `albums` avisa y deja esas fotos en carpetas por fecha. |

## 3. Duplicados y lugar común

### Detección (automática)

- Índice global de **SHA-256** sobre todos los takeouts juntos.
- Google exporta **bytes idénticos** para la misma foto en los dos casos que importan:
  repetida dentro de un takeout (carpeta-año + cada álbum) y presente en takeouts de
  cuentas distintas (fotos familiares compartidas).
- Mismo hash → duplicado exacto: **una** copia física; el resto se registra como
  `skipped-duplicate` apuntando al original. Las pertenencias a álbumes se conservan
  igual en el manifiesto (los álbumes de Synology se arman por API, no por copia física).
- Mismo nombre + **distinto** hash → original vs editado: se conservan ambos.
  Dedup por hash, jamás por nombre (ADR-4 de SPEC).

### Enrutado a lugar común (decisión humana)

Que una foto exista en 2 cuentas no prueba que sea "de la familia": puede ser un
WhatsApp que llegó a todos. Flujo:

1. `t2s scan` → reporte de duplicados cross-account agrupados por álbum,
   cantidad de cuentas y rango de fechas.
2. En `t2s.toml` se marcan los álbumes compartidos (globs) y la raíz compartida.
3. `t2s migrate`: foto cuyo álbum matchea `shared_albums` → espacio compartido;
   el resto → `/home/<user>/Photos` de su cuenta.
4. Foto compartida entre cuentas pero sin álbum marcado → espacio del primer
   `[[users]]` del config (el orden = prioridad); el reporte la lista para ajustar.

## 4. Superficie de CLI

```
t2s ingest   --source DIR            # zips → staging (checkpoint por zip, idempotente)
t2s scan     --source DIR            # inventario + hashes + pares motion + duplicados
                                       # cross-account; NO escribe en destino
t2s migrate  --source DIR [...]      # normalize + plan + dedupe + import (dry-run
     [--apply]                        # por defecto; --apply para escribir de verdad)
t2s albums   --manifest ... --url …  # post-indexación: crea álbumes y asigna fotos
t2s verify   --manifest ...          # origen vs manifiesto vs destino
```

Prioridad de configuración: flags > env (`T2S_*`) > `t2s.toml` > defaults.

## 5. Configuración (`t2s.toml`)

```toml
tz = "America/Argentina/Buenos_Aires"   # epoch del JSON → hora local del EXIF
folder_template = "{yyyy}/{yyyy-MM}"    # también: "{yyyy}", "flat", "album"
motion_policy = "detect"                # detect | keep | mux
duplicate_videos = "archive"             # archive | purge | keep
on_missing_dest = "warn"                # warn | fail | fallback

shared_root = "/volume1/photo/Familia"  # espacio compartido de Synology
shared_albums = ["Vacaciones en Bariloche", "Navidad*"]   # globs

[[users]]
takeout = "/vol0/takeout/mateo"         # staging de esa cuenta
home    = "/volume1/homes/mateo/Photos" # destino personal
owner   = "mateo"                       # usuario o uid:gid para chown
```

## 6. Manifiesto y reanudación

- **JSONL append-only**, una línea por medio (modelo de SPEC §6) más campos:
  `source_user`, `albums`, `duplicate_of`, `motion`.
- Resume: al arrancar se lee el manifiesto y se saltean los `sha256` ya procesados.
- Error por archivo: se registra y se continúa; exit code `2` si hubo fallos.
- Staging: checkpoint por zip (`state.json`); no se re-extrae lo ya extraído.
- Copia (nunca `rename`): origen y destino pueden ser volúmenes o subvolúmenes
  Btrfs distintos (`EXDEV`).

## 7. Arquitectura de módulos (Dart)

```
bin/t2s.dart
lib/
  cli/        subcomandos, flags, config TOML, logging
  ingest/     zips → staging idempotente; detección de carpetas locale-agnóstica
  takeout/    matching de sidecars (4 convenciones), álbum vs carpeta-año
  normalize/  wrapper de exiftool; prioridad de fechas; GPS; QuickTime para videos
  dateparse/  parsers de nombre: Samsung (20250110_091824.jpg), WhatsApp
              (IMG-20230115-WA0001.jpg), PXL, MVIMG, Screenshot, IMG_…, sufijos
              "(1)" / "_edited"; fallback final: date-unknown/
  motion/     detect (XMP MotionPhoto) | keep | mux (port MotionPhoto2, P2)
  dedupe/     índice SHA-256 global; variantes (mismo nombre, distinto hash)
  plan/       routing personal vs shared según config
  import/     copia idempotente, folder templates, owner/chown, EXDEV-safe
  synology/   cliente SYNO.API.Auth (+OTP) y SYNO.Foto.*; degradación elegante
  manifest/   JSONL append + resume
  report/     consola, JSON, CSV, MD
fixtures-synth/   generados y commiteados: jpgs chicos, sidecars, mp4s de ffmpeg
test/              unit + integración sobre fixtures-synth (CI pública)
```

Prioridad de fechas (`normalize`): `photoTakenTime` del sidecar (epoch, con `tz`)
→ EXIF `DateTimeOriginal` → nombre de archivo → mtime → `date-unknown/`.

Sidecars (`takeout/`): `x.json`, `x.jpg.json`, `x.jpg.supplemental-metadata.json`,
sufijos `(1)`, case-insensitive, sin espacios no rompientes (issues #353, #448, #473, #435 de gpth).

## 8. Commits en gitmoji (regla del repo)

- **Commit por funcionalidad autosuficiente.** Más commits chicos > un mega-commit:
  al terminar cada funcionalidad o avance que se sostenga solo, se commitea.
- Formato: **emoji gitmoji + mensaje corto en inglés**, ej. `:tada: first commit`,
  `:sparkles: add scan command`, `:bug: fix sidecar match with (1) suffix`.
- Habituales del proyecto:

| Gitmoji | Uso |
|---|---|
| `:tada:` | commit inicial / release |
| `:sparkles:` | funcionalidad nueva |
| `:bug:` | corrección |
| `:memo:` | documentación |
| `:white_check_mark:` | tests |
| `:recycle:` | refactor |
| `:wrench:` | config / flags |
| `:zap:` | performance |
| `:fire:` | borrado de código/archivos |
| `:truck:` | mover/renombrar |
| `:arrow_up:` | dependencias |
| `:whale:` | Docker |
| `:construction_worker:` | CI |

## 9. Roadmap

| Milestone | Entrega | Criterio de salida |
|---|---|---|
| **M1** | Esqueleto Dart + config + `ingest` + `scan` + reporte + fixtures sintéticos + CI | `t2s scan` sobre los 4 pares reales + sintéticos lista todo sin escribir nada; SPEC/README/AGENTS sincronizados con este plan |
| **M2** | `normalize` | Fechas/GPS correctos desde sidecar con tz; parsers de nombre de archivo; QuickTime dates en videos |
| **M3** | `dedupe` + `plan` + `import` | Corrida completa dry-run/apply idempotente sobre staging; resume tras interrupción verificado |
| **M4** | `motion detect` | MP4 duplicado archivado/purgado; JPG motion importado y verificado en el NAS |
| **M5** | Cliente Synology + `t2s albums` | Login (+OTP), álbumes creados y fotos asignadas post-indexación; degrada a carpetas sin romper |
| **M6** | `verify` + reportes + Docker + releases | Imagen Docker con exiftool; binarios desde GitHub Actions; verificación final de la migración familiar |

## 10. Higiene open source

- Fixtures reales **no** se commitean (son fotos privadas); `fixtures-synth/` sí.
- CI en GitHub Actions corriendo los tests sintéticos en cada PR.
- Releases multiplataforma (`dart compile exe`) + `Dockerfile` (Dart + exiftool).
- Sin telemetría; secretos solo por env/config local; `examples/t2s.example.toml`.
- Atribución en README: gpth (Apache-2.0) y MotionPhoto2 (MIT).
- Documentación y mensajes al usuario en español; código e identificadores en inglés.

## 11. Deuda documental (saldar en M1)

- `SPEC.md` §9: Python → Dart; ADR-1 se reemplaza por "pipeline propio" (D2);
  ADR-5 se confirma con el resultado del Experimento 0 (D5).
- `README.md`: quickstart Dart (`dart pub get`, `dart run bin/t2s.dart`), diagrama
  de pipeline y tabla de flags final.
- `AGENTS.md` §Entorno: agregar toolchain Dart; el venv Python queda solo para
  experimentos con MotionPhoto2 vendorizado.

## 12. Riesgos vivos

| Riesgo | Mitigación |
|---|---|
| Endpoints `SYNO.Foto.*` cambian entre versiones de DSM | Cliente aislado + `docs/SYNO-API.md` con hallazgos; degradar a carpetas |
| 2FA/OTP en DSM bloquea el login por API | Soporte de OTP/app-password documentado; `t2s albums` es opcional |
| 30k+ archivos, NAS con poca RAM | Streaming, isolate pool, `--concurrency` configurable |
| Colisiones de nombre en destino | Sufijo determinista; nunca se pisa un archivo sin flag explícito |
| Synology indexa tarde | `t2s albums` corre aparte, con espera configurable o invocación manual |
