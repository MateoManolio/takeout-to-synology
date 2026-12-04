# AGENTS.md — takeout-to-synology

> Contrato del repo para agentes (OpenCode y otros). Leer completo antes de tocar código.
> Si algo de acá no coincide con el código, gana el código: actualizá este archivo.

## Qué es este proyecto

Herramienta de línea de comandos para migrar una biblioteca de **Google Photos (Google Takeout)** a **Synology Photos** de forma **verificable**: normaliza metadatos, resuelve motion photos, deduplica por contenido, copia al destino correcto y genera un reporte de qué se movió y qué no.

Nació de una migración real de una familia de 6 personas (≈1,5 TB) a un Xpenology con DSM 7.2, y de los huecos concretos que dejó el ecosistema existente.

## Estado

- **Fase:** M1–M6 del plan completos, más el modo `pipeline` y Container Manager. Roadmap en `docs/PLAN.md`.
- **Validado a mano:**
  - Takeout → `gpth` v3 (Dart) funciona, pero **rompe con carpetas en español** (`Google Fotos`, `Fotos del 2022`).
  - `gpth --albums duplicate-copy` genera copias reales en álbumes (el modo por defecto `shortcut` crea symlinks que se rompen fuera del contenedor).
  - **Los JPG del Takeout ya vienen como motion photo**: XMP `MotionPhoto=1` + video embebido (verificado con `exiftool` sobre los fixtures). MotionPhoto2 los detecta y los saltea con `"is already a motion photo, skipping muxing"`, que es el comportamiento correcto.
  - El `.MP4` que acompaña a cada JPG es una **copia suelta del mismo video** (≈5,8 MB vs JPG de ≈10 MB que ya lo contiene). Importar los dos genera un **video duplicado** en Synology Photos.
  - `gpth --copy` es obligatorio cuando origen y destino están en volúmenes distintos (o subvolúmenes Btrfs distintos): `rename()` falla con `EXDEV`.
- **Experimento 0: RESUELTO, positivo (2026-12-03).** Synology Photos **sí reconoce** los JPG motion embebidos del Takeout (verificado con pares reales en el NAS). `--motion-policy detect` confirmado como default: importar el JPG y archivar/purgar el `.MP4` duplicado.
- **Stack decidido:** Dart + `exiftool` (subprocess), pipeline propio portando algoritmos de gpth (Apache-2.0) y MotionPhoto2 (MIT), licencia MIT. Manda `docs/PLAN.md` mientras SPEC se sincroniza.

## Entorno de desarrollo

| Herramienta | Versión / nota |
|---|---|
| macOS (Apple Silicon) | máquina de desarrollo |
| Dart | 3.12+ (`dart`) — stack del producto |
| Python | 3.14 en `.venv` — solo experimentos con MotionPhoto2 |
| `exiftool` | 13.55 (Homebrew) — requerido por MotionPhoto2 y por las etapas que escriben EXIF |
| `ffmpeg` | Homebrew |
| MotionPhoto2 | vendorizado en `tools/MotionPhoto2` (MIT, Petr Vyskočil) |

Setup reproducible:

```bash
cd ~/Proyectos/takeout-to-synology
dart pub get
dart test

# Solo para experimentos con MotionPhoto2 vendorizado:
python3 -m venv .venv
.venv/bin/pip install -r tools/MotionPhoto2/requirements.txt
brew install exiftool ffmpeg
```

Prueba rápida de que el entorno está sano:

```bash
dart run bin/t2s.dart --help
dart test
```

Y para el mux de un fixture real:

```bash
.venv/bin/python tools/MotionPhoto2/motionphoto2.py \
  --input-image fixtures/2025-motion-samples/20250110_091824.jpg \
  --input-video fixtures/2025-motion-samples/20250110_091824.MP4 \
  --output-file /tmp/mp2test/out.jpg
exiftool -a -G1 -s /tmp/mp2test/out.jpg | grep -i motion
```

Debe mostrar `MotionPhoto: 1` y `MotionPhotoVersion`.

## Estructura

```
takeout-to-synology/
├── AGENTS.md              # este archivo
├── README.md              # vista general
├── bin/t2s.dart           # entrypoint del CLI
├── lib/src/               # producto: cli, config, ingest, scan, takeout, motion, migrate, synology, report
├── test/                  # suite sobre fixtures sintéticos
├── tool/gen_fixtures.dart # generador de fixtures sintéticos
├── docs/
│   ├── PLAN.md            # plan de implementación: decisiones + roadmap
│   ├── SPEC.md            # especificación funcional y CLI
│   ├── SYNOLOGY-API.md    # endpoints no oficiales que usa `albums`
│   ├── CHECKLIST.md       # checklist operativo de una migración real
│   └── IMPROVEMENTS.md    # issues de upstream mapeados a features
├── fixtures/
│   ├── README.md
│   └── 2025-motion-samples/   # 4 pares JPG+MP4+JSON reales (no se commitean)
├── fixtures-synth/        # fixtures sintéticos commiteados (tests y CI)
├── examples/
│   ├── t2s.example.toml   # configuración de referencia
│   └── t2s.synology.toml  # configuración para Docker/Container Manager
├── compose.yaml           # proyecto para Synology Container Manager
└── tools/
    └── MotionPhoto2/      # vendor, MIT (referencia para la etapa mux)
```

## Dominio: lo que hay que saber

### Google Takeout
- Estructura: `Takeout/Google Photos/Photos from <año>/…` (en inglés) o `Google Fotos/Fotos del <año>/…` (español). **El nombre de las carpetas depende del idioma de la cuenta.**
- Cada foto puede tener un sidecar `.json` con `photoTakenTime`, `geoData`, etc. Los editados traen `.supplemental-metadata.json`.
- La misma foto aparece en su carpeta de año **y** en cada álbum al que pertenece → duplicados por diseño.
- Los Motion Photos salen como **par** `IMG_x.jpg` + `IMG_x.mp4` (no como archivo único).

### Motion Photo (formato)
- Un solo archivo: imagen (JPEG/HEIC/AVIF) con el video **appendeado** al final.
- XMP: `GCamera:MotionPhoto=1`, `MotionPhotoVersion`, `MotionPhotoPresentationTimestampUs`; `GContainer:DirectoryItem*` describe los segmentos. Variantes legacy: `MicroVideoOffset`; Samsung: `MotionPhoto_Data`.
- Especificación: https://developer.android.com/media/platform/motion-photo-format
- Herramientas: MotionPhoto2 (mux), MotionMiner (unmux).

### Synology Photos
- Indexa **solo** dos raíces: `/photo` (espacio compartido) y `/home/Photos` (espacio personal). Nada más es visible para la app.
- Las miniaturas/previews van a `@eaDir`; la base vive en carpetas de sistema (`@synofoto`), no en la carpeta de fotos.
- Los **álbumes son entidades de la base**, no carpetas: solo se crean por la API (`SYNO.Foto.*`, no oficial).
- Permisos del espacio compartido: `Full Access` o `Custom` con roles por carpeta (Viewer/Downloader/Uploader/Manager), solo hasta 2 niveles.
- Soporta motion photos en algunos formatos/versiones; requiere reindexar.

## Reglas de trabajo

1. **Dry-run por defecto.** Ninguna operación destructiva corre sin `--apply`.
2. **Nunca borrar el origen.** Los `.zip` del Takeout son la única fuente de verdad.
3. **Idempotencia.** Todo import deja un manifiesto en el destino; correr dos veces no duplica.
4. **La API no oficial de Synology es opcional.** Si falla, el flujo debe seguir con carpetas y avisar.
5. **Nada de symlinks en la salida.** El modo `shortcut` de gpth no es portable; usar copias o hardlinks del mismo filesystem.
6. **Idioma:** documentación y mensajes al usuario en **español**; identificadores, código y nombres de archivo en **inglés**.
7. **Tests con fixtures sintéticos commiteados** (`fixtures-synth/`, generados con `tool/gen_fixtures.dart`). Los fixtures reales (`fixtures/`) son para validación manual y no se commitean.
8. **Commits en gitmoji, por funcionalidad.** El repo se publica como open source en GitHub: al terminar cada funcionalidad o avance autosuficiente se commitea — más commits chicos > un mega-commit. Formato: emoji gitmoji + mensaje corto en inglés, ej. `:tada: first commit`, `:sparkles: add scan command`, `:bug: fix sidecar match with (1) suffix`. Tabla completa en `docs/PLAN.md` §8.

## Trampas conocidas (ya nos pasaron)

| Síntoma | Causa | Solución |
|---|---|---|
| `Invalid cross-device link (errno 18)` | `rename()` entre volúmenes o **subvolúmenes Btrfs** distintos | usar `--copy` o forzar mismo subvolumen |
| Álbumes vacíos | modo `shortcut` (symlinks con rutas del contenedor) | `--albums duplicate-copy` |
| "no year folders" | Takeout en español/alemán | normalizar nombres o cuenta en inglés |
| `KeyError: 'geoDataExif'` | GPTH 2.2.2 (Python) asume GPS siempre presente | GPTH v3 (Dart) |
| Mismo nombre, distinto tamaño | original vs editado, o colisión de nombres | deduplicar por **hash**, nunca por nombre |
| `$$` en compose | Compose interpola `$VAR` | escapar con `$$` |
| Uploads >100 MB | límite del plan Free de Cloudflare | no migrar por el túnel |

## Referencias

- GPTH: https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper
- MotionPhoto2: https://github.com/PetrVys/MotionPhoto2
- Android Motion Photo format: https://developer.android.com/media/platform/motion-photo-format
- Issues mapeados: `docs/IMPROVEMENTS.md`
