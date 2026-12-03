# takeout-to-synology

Migración **verificable** de Google Photos (Google Takeout) a Synology Photos:
normaliza metadatos, resuelve motion photos, deduplica por contenido, importa al
NAS y reporta exactamente qué se movió.

> Estado: **M1 en desarrollo** (ingest + scan funcionando). Roadmap completo en
> [`docs/PLAN.md`](docs/PLAN.md). Contexto para agentes en [`AGENTS.md`](AGENTS.md).

## El problema

`gpth` resuelve la mayor parte de la ingesta, pero deja tres huecos:

1. **Idioma**: rompe con carpetas en español (`Google Fotos`, `Fotos del 2022`).
2. **Motion photos**: el Takeout trae `JPG + MP4` separados; Synology los muestra
   como dos ítems. Los JPG ya vienen con el video embebido: hay que **evitar el
   duplicado**, no muxear (Experimento 0, positivo: Synology reconoce el motion).
3. **Destino y verificación**: mover a Synology tiene trampas (subvolúmenes Btrfs,
   permisos, álbumes que solo existen en la base) y no hay forma de probar que no
   se perdió nada.

## Idea

```
Takeout (.zip o carpeta)
        │
        ▼
[1] ingest     locale-agnóstico, reanudable (checkpoint por zip)
[2] scan       fechas, motion, duplicados, álbumes, sidecars huérfanos
[3] normalize  EXIF/GPS/QuickTime desde los .json (con tz configurable)
[4] plan       routing personal (/home/Photos) vs espacio compartido
[5] import     copia idempotente + manifiesto JSONL
[6] albums     API de Synology Photos (post-indexación)
[7] verify     manifiesto vs origen vs destino
```

## Quickstart (desarrollo)

Requisitos: Dart 3.5+, `exiftool` y `ffmpeg` (Homebrew). Solo `ffmpeg` hace
falta para regenerar los fixtures sintéticos.

```bash
dart pub get
dart run bin/t2s.dart --help
dart test
```

Ejemplo de uso:

```bash
# 1. Descomprimir los takeout-*.zip a un staging (idempotente y reanudable)
dart run bin/t2s.dart ingest --source ~/Downloads/takeout --staging ~/takeout-staging

# 2. Inventario: fechas, motion photos, duplicados y sidecars huérfanos
dart run bin/t2s.dart scan --source ~/takeout-staging --report scan.json

# 3. Migrar a Synology (dry-run; --apply para copiar de verdad)
dart run bin/t2s.dart migrate --source ~/takeout-staging \
  --dest /volume1/homes/mateo/Photos --tz America/Argentina/Buenos_Aires
dart run bin/t2s.dart migrate --source ~/takeout-staging \
  --dest /volume1/homes/mateo/Photos --tz America/Argentina/Buenos_Aires --apply

# 4. Verificar que no se perdió nada (destino vs manifiesto y origen)
dart run bin/t2s.dart verify --dest /volume1/homes/mateo/Photos \
  --source ~/takeout-staging --deep --report verify.json
```

Con `[[users]]` en `t2s.toml` se migran varias cuentas en una sola corrida,
con deduplicación global: la primera cuenta gana y las demás quedan
registradas como duplicadas en el manifiesto.

`scan` no escribe en el destino y es seguro repetirlo. `migrate` es dry-run
por defecto, deja un manifiesto JSONL en `<dest>/.t2s/manifest.jsonl` y es
reanudable: si se corta, volver a correrlo no duplica ni re-copia. `verify`
compara el destino con el manifiesto (existencia y tamaño; `--deep` además el
hash) y, si le pasás `--source`, que todos los medios del staging hayan quedado
registrados (importados, duplicados o motion salteados).

> Nota: `migrate` normaliza la copia canónica en el destino. Correr
> `normalize` sobre el staging antes de migrar puede romper la deduplicación
> (los duplicados de año/álbum dejarían de ser byte a byte idénticos); ese
> comando queda para quien quiera normalizar un árbol en el lugar.

### Álbumes en Synology Photos

Después de que Synology indexe los archivos, los álbumes se crean por la API
(no como carpetas):

```bash
export T2S_SYNOLOGY_PASSWORD='...'      # usuario admin del espacio compartido
export T2S_PASSWORD_MATEO='...'         # contraseña DSM de cada cuenta personal
dart run bin/t2s.dart albums --check    # diagnóstico de login y endpoints
dart run bin/t2s.dart albums --wait 300 # dry-run: qué se crearía/agregaría
dart run bin/t2s.dart albums --apply --wait 300
```

Cada espacio personal se administra con su propio usuario DSM (ver
`docs/SYNOLOGY-API.md` y el bloque `[[users]]`). Si un espacio falla, el resto
continúa. Los archivos que todavía no aparecen indexados se reportan como
"sin indexar" para reintentar.

### Motion photos

Los JPG del Takeout ya traen el video embebido. Con `motion_policy = "detect"`
(default) se importa el JPG y el `.MP4` suelto se trata como duplicado:

| `duplicate_videos` | Qué hace con el MP4 suelto |
|---|---|
| `archive` (default) | lo mueve a `<staging>/.t2s/duplicate-videos/` |
| `purge` | lo borra (el origen `.zip` nunca se toca) |
| `keep` | lo deja en el staging |

`motion_policy = "keep"` importa imagen y video por separado. El mux real de
pares sin video embebido (`mux`) todavía no está implementado: avisa y los
importa como imagen + video.

## Estructura

```
takeout-to-synology/
├── bin/t2s.dart            # entrypoint del CLI
├── lib/src/                # cli, config, ingest, scan, takeout, motion, report
├── test/                   # suite sobre fixtures sintéticos
├── fixtures-synth/         # fixtures commiteados (los reales no se versionan)
├── docs/PLAN.md            # decisiones y roadmap
├── docs/SPEC.md            # especificación funcional
└── tools/MotionPhoto2/     # referencia MIT para la etapa mux
```

## Roadmap

- **M1** (hecho): `ingest` + `scan`.
- **M2** (hecho): `normalize` (EXIF/GPS/QuickTime desde sidecars, `tz` configurable).
- **M3** (hecho): deduplicación global, routing de álbumes compartidos, `import` con manifiesto y resume.
- **M4** (hecho): políticas de motion photos (`detect`/`keep`) y manejo del video duplicado (`archive`/`purge`/`keep`).
- **M5** (hecho): cliente `SYNO.Foto.*`, `t2s albums` con credenciales por espacio, `--check` y `--wait`.
- **M6** (hecho): `verify`, reportes JSON, Dockerfile y workflow de releases.

## Docker

La imagen incluye el binario compilado y `exiftool` (no hace falta Dart en el
NAS):

```bash
docker build -t t2s .
docker run --rm -v /volume1:/volume1 -v ~/takeout:/takeout t2s --help
docker run --rm -e T2S_SYNOLOGY_PASSWORD=... \
  -v /volume1:/volume1 -v ~/takeout:/takeout \
  t2s migrate --config /volume1/t2s.toml --apply
```

## Releases

```bash
git tag v0.1.0 && git push --tags
```

El workflow `.github/workflows/release.yml` compila binarios para Linux x64,
macOS arm64 y Windows x64 y los adjunta al release.

## Licencia

MIT. Atribuciones: [gpth](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper)
(Apache-2.0) por los algoritmos de parsing portados y
[MotionPhoto2](https://github.com/PetrVys/MotionPhoto2) (MIT) por la lógica de mux.
