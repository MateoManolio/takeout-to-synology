# Mejoras posibles — issues de upstream

> Relevados el 2026-12-03 desde los repos de referencia. Cada item está mapeado a una parte de `SPEC.md`.
> Los números linkean al issue original.

## A. Ingesta y localización (etapa *normalize*)

- [#461 · Support non-English Google account languages](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/461) — **nuestro caso exacto** (`Google Fotos`, `Fotos del 2022`).
- [#473 · Non-breaking space in folder names causes gpth to find no photos](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/473) — el espacio invisible que rompe el matching.
- [#446 · How to pass year folders](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/446) — cómo se espera la estructura.
- [#482 · does not find any photos](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/482) y [#484 · Not finding Videos](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/484) — fallos de detección.
- [#389 · Emojis in album names](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/389) — nombres raros en álbumes.
- [#435 · lowercase file names and json names](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/435) — matching de sidecars case-insensitive.
- [#481 · Normalize filenames for case-insensitive tools](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/481) — destino Windows/SMB.
- [#353 · Google Photos adds a suffix to json file](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/353) y [#448 · New .json file name conventions](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/448) — `.supplemental-metadata.json`, el que nos dejó fotos sin fecha.

## B. Formatos y archivos especiales (etapa *media policy*)

- [#460 · Video files belonging to "live photos" are not handled](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/460) — **la feature estrella**.
- [#266 · Populating video timestamp from its thumbnail](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/266) — fecha de los videos.
- [#381 · .MP files and other leftovers not moved to ALL_PHOTOS](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/381) — `*.MP.jpg` de Pixel.
- [#324 · Does not recognize files that end in ".MP" as videos](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/324).
- [#462 · .dng (RAW) images are skipped](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/462) y [#271 · CR2 RAW files left behind](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/271) — RAW.
- [#480 · Not working with new file format](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/480) — formatos nuevos.

## C. Fechas, EXIF y GPS

- [#377 · Script crashes when key 'geoDataExif' not found](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/377) — **el crash que vivimos**.
- [#468 · FIXED and FOR YOUR REVIEW: trouble with set_file_geo_data](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/468).
- [#441 · GPS data issue](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/441).
- [#436 · Wrong Date of Creation set](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/436) y [#450 · Only "date modified" is changed](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/450) — fecha de creación vs modificación.
- [#371 · Sets last modified, but not file created date](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/371).
- [#455](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/455), [#452](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/452), [#434](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/434), [#396](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/396), [#395](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/395), [#350](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/350), [#398](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/398) — el ruido de "couldn't find date" (2.539 en nuestra corrida).
- [#319 · Files dated 1957-1969?](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/319) — timestamps corruptos.
- [#273 · Add people tag information from JSON to EXIF](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/273) — caras/personas.

## D. Álbumes

- [#355 · Album links broken](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/355) y [#276 · Shortcuts created with wrong path](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/276) — **el problema de los symlinks** (`shortcut` default).
- [#451 · Creating shortcut for ._MOVIE.mp4 failed](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/451) — casos de video en álbumes.

## E. Estabilidad y rendimiento

- [#433 · Crash when source and destination folders are on different drives](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/433) — **nuestro `EXDEV`**.
- [#443 · 300GB+: PathNotFoundException](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/443) — bibliotecas grandes.
- [#339 · Crash when finding duplicates with a lot of photos](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/339) — memoria.
- [#352 · Unhandled exception: PathNotFoundException on macOS](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/352).
- [#475 / #469 · Code 13](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/475) — errores de ejecución.

## F. Plataforma y UX

- [#310 · Add Apple Silicon builds](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/310) — relevante para correr en la Mac M5.
- [#494 / #490 / #394 / #432](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/494) — problemas de PowerShell/Windows.
- [#479 · Sharing the $39 cost for Metadata Fixer](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/479) — demanda de pago por resolver metadatos: señal de mercado.
- [#478 · Scripting toolkit for additional manipulation](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/478) — **pide exactamente lo que queremos construir**.
- [#445 · Virus Total Detection](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/445) — falsos positivos de AV.
- [#465 · Simple Gallery is full of ads](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/465) — ruido, no aplica.

## G. Hallazgos propios (no están upstream)

- **Takeout ya entrega los motion photos armados**: el JPG trae `MotionPhoto=1` + video embebido y el `.MP4` al lado es una copia suelta. MotionPhoto2 lo detecta y saltea ("already a motion photo"). Consecuencia de diseño: el trabajo no es muxear, es **archivar/eliminar el video duplicado** y verificar que Synology reconozca el JPG.
- **Bug en MotionPhoto2**: `--output-directory` junto con `--input-image/--input-video` lanza `TypeError` porque compara `copy_unmuxed is not None` en vez de `is True`. Workaround: usar `--output-file`. Candidato a PR.
- **Colisiones de nombre**: mismo basename con distinto tamaño (original vs editado) → deduplicar por hash, no por nombre.
- **Subvolúmenes Btrfs**: `rename()` falla incluso dentro del mismo volumen si cambia la carpeta compartida (`EXDEV`). Documentar como regla de destino.
- **`--albums shortcut`** produce symlinks con rutas absolutas del contenedor: inservibles fuera de él.

## Prioridad sugerida

| Prioridad | Item | Por qué |
|---|---|---|
| P0 | A (#461, #473) | desbloquea la migración en español |
| P0 | D (#355, #276) | álbumes rotos en la salida |
| P0 | E (#433) | ya nos bloqueó horas |
| P1 | B (#460, #266) | la feature diferenciadora |
| P1 | C (#377) | crash que rompe corridas |
| P2 | A (#353, #448) | fotos sin fecha |
| P2 | G (MotionPhoto2 bug) | PR chico, buena entrada |
