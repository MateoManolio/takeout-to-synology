# fixtures

Muestras reales para desarrollo y tests. **No se versionan** (son fotos personales, ver `.gitignore`).

## `2025-motion-samples/`

4 pares de **motion photos** exportados por Google Takeout:

```
20250110_091824.jpg
20250110_091824.jpg.supplemental-metadata.json
20250110_091824.MP4
...
```

Sirven para:

- Probar el muxing con MotionPhoto2 (imagen + video → un solo archivo con XMP).
- Verificar el matching por nombre y por EXIF.
- Medir el tamaño del resultado (foto ~2 MB + video ~6 MB → ~16 MB muxeado).

## Cómo usarlas

```bash
.venv/bin/python tools/MotionPhoto2/motionphoto2.py \
  --input-image fixtures/2025-motion-samples/20250110_091824.jpg \
  --input-video fixtures/2025-motion-samples/20250110_091824.MP4 \
  --output-file /tmp/out.jpg
```

## Cómo agregar más

1. Bajá un Takeout (o un álbum) con Google Photos.
2. Copiá 5-10 pares `JPG/HEIC + MP4` con el mismo basename.
3. Mantené los `.json` al lado: son los que dan fecha y GPS.

> No agregues bibliotecas completas acá: los fixtures son muestras chicas, no datasets.
