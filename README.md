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

# 3. Normalizar metadatos (dry-run; --apply para escribir con exiftool)
dart run bin/t2s.dart normalize --source ~/takeout-staging \
  --tz America/Argentina/Buenos_Aires
dart run bin/t2s.dart normalize --source ~/takeout-staging \
  --tz America/Argentina/Buenos_Aires --apply
```

`scan` no escribe en el destino: es seguro correrlo las veces que haga falta.
`normalize` es dry-run por defecto y deja un journal para no repetir archivos
(`<staging>/.t2s/normalize-state.json`).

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
- **M3**: deduplicación global + `import` con manifiesto y resume.
- **M4**: política de motion photos (`detect`/`keep`/`mux`).
- **M5**: cliente `SYNO.Foto.*` y `t2s albums`.
- **M6**: `verify`, reportes, Docker y releases.

## Licencia

MIT. Atribuciones: [gpth](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper)
(Apache-2.0) por los algoritmos de parsing portados y
[MotionPhoto2](https://github.com/PetrVys/MotionPhoto2) (MIT) por la lógica de mux.
