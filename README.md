# takeout-to-synology

Migración **verificable** de Google Photos a Synology Photos: normaliza el Takeout, resuelve motion photos, deduplica por contenido, importa al NAS y reporta exactamente qué se movió.

> Estado: investigación + prototipo. Ver `docs/SPEC.md` y `AGENTS.md`.

## El problema

`gpth` resuelve el 80% de la ingesta, pero deja tres huecos:

1. **Idioma**: rompe con carpetas en español (`Google Fotos`, `Fotos del 2022`).
2. **Motion photos**: el Takeout trae `JPG + MP4` separados y Synology los muestra como dos ítems.
3. **Destino y verificación**: mover a Synology tiene trampas (subvolúmenes, permisos, álbumes que solo existen en la base de datos) y no hay forma de probar que no se perdió nada.

## Idea

Un CLI (contenedor Docker) que hace el último kilómetro:

```
Takeout (.zip o carpeta)
        │
        ▼
[1] ingesta locale-agnóstica      → detecta años por los 4 dígitos finales
[2] normalización de metadatos    → fechas/GPS desde JSON (gpth o port propio)
[3] política de motion photos     → keep | mux (MotionPhoto2) | unmux
[4] deduplicación por hash        → prioridad determinista (álbum > fecha)
[5] import a Synology             → /photo/<user> o /home/Photos + chown
[6] verificación y reporte        → manifiesto + conteos + faltantes
```

## Quickstart (desarrollo)

```bash
python3 -m venv .venv
.venv/bin/pip install -r tools/MotionPhoto2/requirements.txt
brew install exiftool ffmpeg
```

Prueba del muxer con un fixture real:

```bash
.venv/bin/python tools/MotionPhoto2/motionphoto2.py \
  --input-image fixtures/2025-motion-samples/20250110_091824.jpg \
  --input-video fixtures/2025-motion-samples/20250110_091824.MP4 \
  --output-file /tmp/out.jpg
```

## Estructura

- `AGENTS.md` — contexto y reglas para agentes.
- `docs/SPEC.md` — especificación funcional, CLI y modelo de datos.
- `docs/IMPROVEMENTS.md` — issues de upstream mapeados a features.
- `fixtures/` — muestras reales (no versionadas).
- `tools/MotionPhoto2` — vendor MIT.

## Licencia

Pendiente de definir. El vendor `tools/MotionPhoto2` es MIT (© Petr Vyskočil).
