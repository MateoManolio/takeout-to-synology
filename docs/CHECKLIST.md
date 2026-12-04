# Checklist de migración — takeout-to-synology

> Guía operativa para una migración real (varias cuentas, biblioteca grande).
> Usala de arriba hacia abajo. Cada bloque tiene comandos y un **criterio de
> avance**: si no se cumple, no sigas al siguiente.
>
> Los ejemplos usan macOS/Linux. En Windows usá `t2s.exe` y rutas con `\`.

## 0. Decisiones previas

- [ ] **Tamaño y espacio.** Calculá el tamaño total de la biblioteca.
      Necesitás espacio para el staging (descomprimido) **y** para el destino
      final, más ~10% de margen.
- [ ] **Zona horaria** (`tz`): la del lugar donde se tomaron las fotos
      (ej. `America/Argentina/Buenos_Aires`). Sin esto, las horas pueden
      quedar corridas.
- [ ] **Layout de carpetas**: `{yyyy}/{yyyy-MM}` (recomendado),
      `{yyyy}/{MM}/{dd}`, `{yyyy}`, `{album}` o `flat`. Tokens: `{yyyy}`,
      `{yyyy-MM}`, `{mm}`/`{MM}`, `{dd}`/`{DD}`, `{album}`.
- [ ] **Qué muestra Synology**: la app siempre muestra una cronología; el
      layout de carpetas se ve en File Station y en la vista "Carpetas".
- [ ] **Motion photos**: `detect` (recomendado), `keep` (importar imagen y
      video por separado) o `mux` (todavía no implementado; se comporta como
      `detect`).
- [ ] **Videos duplicados del motion**: `archive` (recomendado), `purge` o
      `keep`.
- [ ] **Álbumes compartidos** (si aplica): lista exacta de nombres y la ruta
      del espacio compartido (`shared_root`, normalmente `/volume1/photo`).
- [ ] **Usuarios DSM** por cuenta personal (con acceso a Synology Photos) y
      si usan 2FA.
- [ ] **Piloto**: elegir la cuenta más chica para la primera corrida completa.

## 1. Preparar el entorno

- [ ] `exiftool` disponible (o usar la imagen Docker).
- [ ] `t2s --version` responde.
- [ ] `t2s.toml` creado desde `examples/t2s.example.toml`, con `[synology]` y
      un bloque `[[users]]` por cuenta (sin contraseñas en el archivo).
- [ ] Por cuenta: carpeta de `zips` (opcional) y `takeout` (staging) definidos.
- [ ] Variables de entorno cargadas:
      - `T2S_SYNOLOGY_PASSWORD` (usuario admin del espacio compartido)
      - `T2S_PASSWORD_<NOMBRE>` por cada cuenta personal (o `dsm_password_env`)
      - `T2S_SYNOLOGY_OTP` solo si hay 2FA
- [ ] **Backup**: los `.zip` del Takeout intactos y en un solo lugar. No se
      borran en ningún paso.

> **Alternativa sin comandos**: con Synology Container Manager podés levantar
> todo como Project usando `compose.yaml` + `examples/t2s.synology.toml`
> (`t2s pipeline --apply --deep --albums`). Ver el README.

## 2. Takeout

- [ ] Exportar **solo Google Photos** en takeout.google.com.
- [ ] Descargar **todos** los `.zip` (pueden ser decenas).
- [ ] Guardarlos juntos en una carpeta dedicada, sin renombrar.
- [ ] Anotar: cantidad de cuentas, fechas de exportación y tamaños.

## 3. Ingesta (descomprimir)

```bash
t2s ingest --source <carpeta-con-zips> --staging <carpeta-de-trabajo>
```

- [ ] Termina sin errores: `... 0 errores`.
- [ ] Si se corta o se cancela: **volver a correr el mismo comando** (retoma
      donde quedó; no repite trabajo).
- [ ] El staging contiene `Takeout/Google Photos/` o `Takeout/Google Fotos/`.
- [ ] Criterio: `Entradas: N extraídas` y sin errores pendientes.

## 4. Inventario (scan)

```bash
t2s scan --source <staging> --report scan.json
```

- [ ] Revisar en pantalla (y en `scan.json`):
      - medios, imágenes y videos;
      - origen de fechas (`sidecar`, `nombre`, `mtime`, `desconocida`);
      - años y clasificación de carpetas (año vs álbum);
      - motion photos (pares y cuántos tienen video embebido);
      - duplicados exactos y variantes (mismo nombre, distinto contenido);
      - sidecars huérfanos.
- [ ] **Freno**: si una parte importante queda `desconocida` o las carpetas se
      clasifican mal, investigar antes de migrar (nombres raros, Takeout
      incompleto, otra cuenta).
- [ ] Criterio: los totales coinciden con lo esperado para esa cuenta.

## 5. Ensayo (dry-run)

```bash
t2s migrate --config t2s.toml
```

- [ ] No se escribe nada (ni en Synology ni en el staging).
- [ ] Revisar por cuenta:
      - `Importar` ≈ medios únicos;
      - `Ya existen` (0 la primera vez);
      - `Duplicadas` (si ya migraste otra cuenta);
      - `Motion suelto` (videos que no se importan);
      - `Errores: 0`.
- [ ] Revisar las rutas de muestra (año/mes correctos, nombre correcto).
- [ ] Confirmar espacio libre real en el destino.
- [ ] Criterio: los números tienen sentido y los destinos son los correctos.

## 6. Migración real (piloto con una cuenta)

```bash
t2s migrate --config t2s.toml --user <cuenta> --apply
```

- [ ] Si aparece un error: leer el mensaje, corregir (permisos, espacio) y
      **volver a correr**; no duplica ni re-copia lo ya hecho.
- [ ] Criterio: `Errores: 0`.
- [ ] Abrir Synology Photos y revisar 5 fotos, 1 video y 1 motion photo:
      fechas, orden cronológico, reproducción con audio.
- [ ] Buscar una foto con GPS y revisar que la ubicación sea correcta.

## 7. Resto de las cuentas

```bash
t2s migrate --config t2s.toml --apply
```

- [ ] Repetir el control visual por cuenta.
- [ ] Revisar que las fotos compartidas entre cuentas aparezcan **una sola
      vez** (la primera cuenta del config gana) y queden registradas como
      duplicadas en el manifiesto de las demás.
- [ ] Criterio: 0 errores; conteos de duplicados estables.

## 8. Indexación y álbumes

Antes de configurar credenciales, tené en cuenta:

- La URL de DSM es `https://<IP-del-NAS>:5001` (recomendado) o
  `http://<IP-del-NAS>:5000`. Usá la IP de la LAN, no `localhost` (menos desde
  un contenedor).
- Con certificado self-signed: `verify_tls = false`.
- El usuario de `[synology].username` es el que crea álbumes en el **espacio
  compartido** (normalmente admin). Cada espacio personal usa su propio login
  DSM (`dsm_user` + `T2S_PASSWORD_<CUENTA>`).
- Si **no hay 2FA**, no hace falta `T2S_SYNOLOGY_OTP`.

- [ ] Esperar a que Synology termine de indexar (las fotos se ven en la app).
      Si no aparecen, forzar reindexado desde Synology Photos.
- [ ] Recordar que Synology **no expone álbumes del espacio compartido por
      API**: esas fotos quedan en carpetas por fecha (el comando lo avisa). Los
      álbumes personales sí se crean.
- [ ] `t2s albums --check` → todas las cuentas responden OK.
- [ ] `t2s albums` (dry-run) → "se crearía" / "existente" y fotos matcheadas.
- [ ] `t2s albums --apply --wait 300`.
- [ ] Si quedan "sin indexar": esperar y repetir con `--wait`.
- [ ] Criterio: 0 sin indexar, 0 errores; los álbumes tienen las fotos
      esperadas.

## 9. Verificación final

```bash
t2s verify --config t2s.toml
t2s verify --config t2s.toml --deep --report verify.json
```

- [ ] `Resultado: OK` en ambos.
- [ ] Guardar `scan.json`, `verify.json` y los manifiestos
      (`<dest>/.t2s/manifest.jsonl`).
- [ ] Revisión visual final: cronología general, motion, álbumes, búsqueda por
      fecha/ubicación.
- [ ] Criterio: sin faltantes, sin tamaños/hashes distintos, sin medios sin
      contabilizar.

## 10. Cierre

- [ ] Conservar los `.zip` del Takeout al menos unos meses.
- [ ] Opcional: borrar el staging cuando la verificación esté OK.
- [ ] Completar el registro de la corrida (abajo).

## Problemas comunes

| Síntoma | Causa probable | Solución |
|---|---|---|
| `exiftool no está instalado` | Migrate normaliza por defecto | Instalar exiftool o usar `--no-normalize` |
| `No se encontró una estructura de Google Photos` | `--source` apunta mal | Apuntar a la carpeta que contiene `Takeout/` |
| `No se pudo crear el destino` | Ruta/permisos | Revisar; usar `on_missing_dest`/`fallback_dest` |
| Faltan archivos en `verify` | Archivo borrado/movido después de migrar | Volver a correr `migrate` (re-importa lo faltante) |
| Álbumes con fotos "sin indexar" | Synology todavía no indexó | Esperar y repetir con `--wait 300` |
| `albums --check` da 400/403/404 | Usuario/clave/OTP | Revisar contraseña, `T2S_SYNOLOGY_OTP` y 2FA |
| `albums` da 105 | Usuario sin acceso a Photos | Darle acceso en DSM |
| Fechas corridas unas horas | `tz` incorrecto o ausente | Corregir `tz` y volver a migrar las afectadas |
| Videos duplicados del motion | Política `detect` con `keep` | Revisar `duplicate_videos` |
| Motion no reproduce audio | Archivo o indexación | Reindexar; revisar que sea el JPG (no el MP4) |
| Container Manager no muestra logs (`No such container`) | Bug de la UI con contenedores de proyecto | Abrir `<host>/docker/t2s/logs/pipeline.log` en File Station o usar `sudo docker logs` |

## Registro de la corrida

| Dato | Valor |
|---|---|
| Fecha | |
| Cuentas migradas | |
| Medios en origen | |
| Importados | |
| Duplicados entre cuentas | |
| Motion videos archivados | |
| Álbumes creados / existentes | |
| Fotos agregadas a álbumes | |
| Resultado de `verify --deep` | |
| Observaciones | |
