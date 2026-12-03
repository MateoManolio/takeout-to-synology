# fixtures-synth

Fixtures **sintéticos** y commiteados: los tests y el CI corren sobre esto para
que cualquiera pueda clonar el repo y ejecutar la suite sin fotos personales.
Los fixtures reales viven en `fixtures/` y **no** se versionan.

## Contenido

Tres árboles que imitan Google Takeout:

```
takeout-en/Takeout/Google Photos/     # cuenta en inglés
├── Photos from 2019/                 # carpeta de año (fechas coinciden)
│   ├── IMG_20190714_182203.jpg                  → fecha desde el nombre
│   ├── IMG_20190715_101500.jpg                  → fecha desde el sidecar
│   ├── IMG_20190715_101500.jpg.supplemental-metadata.json
│   ├── MVIMG_20190716_120000.jpg                → motion photo embebido (XMP)
│   ├── MVIMG_20190716_120000.mp4                → video suelto duplicado
│   └── IMG_1234.jpg                             → sin fecha en el nombre (fallback mtime)
├── Vacaciones 2019/                  # álbum (fechas mezcladas, no es carpeta de año)
│   ├── IMG_20190714_182203.jpg                  → duplicado exacto del de 2019
│   ├── IMG_20190715_101500.jpg                  → mismo nombre, distinto contenido (variante)
│   ├── IMG_20200101_000000.jpg
│   └── IMG_20200101_000000.jpg.json             → sidecar con convención vieja
└── huerfano.jpg.json                 # sidecar sin media (se reporta como huérfano)

takeout-es/Takeout/Google Fotos/      # cuenta en español
├── Fotos del 2022/                   # carpeta de año
│   ├── IMG-20220115-WA0001.jpg                  → WhatsApp: fecha sin hora
│   ├── PXL_20220116_123456789.jpg               → Pixel
│   ├── PXL_20220118_090000.jpg                  → par de video sin motion embebido
│   └── PXL_20220118_090000.mp4
└── Cumple 2022/                      # álbum: el nombre tiene año pero las fechas no coinciden
    ├── IMG_20211231_235959.jpg
    └── VID_20220117_101010.mp4
```

Los JPEG son imágenes 2×2 válidas generadas con `ffmpeg`; el "video" es un MP4
sintético mínimo (cajas `ftyp` + `mdat`). El motion photo arma un XMP
`GCamera:MotionPhoto="1"` real y appendea el video, igual que un archivo de
Google Photos.

## `normalize/`

Muestras para los tests de la etapa `normalize`:

- `photo.jpg`: JPEG mínimo válido.
- `video.mp4`: MP4 real (1 s, 32×32, generado con `ffmpeg`) para que `exiftool`
  pueda escribir fechas QuickTime.

## Regenerar

Requiere `ffmpeg` en el PATH (solo para regenerar; el CI usa lo commiteado):

```bash
dart run tool/gen_fixtures.dart
```

Después del cambio, correr `dart test` y commitear los archivos generados.
