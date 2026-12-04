# Synology Photos API (no oficial)

> Implementado en `t2s albums`. DSM 7.2. La API interna puede cambiar entre
> versiones: validala contra tu NAS con `t2s albums --check`.

## Autenticación

```
POST /webapi/auth.cgi
api=SYNO.API.Auth&version=3&method=login
&account=<usuario>&passwd=<clave>&session=webui&format=sid
&enable_syno_token=yes[&otp_code=<código>]
```

Respuesta: `data.sid` (+ `data.synotoken` cuando está disponible). Las llamadas
siguientes mandan `Cookie: id=<sid>` y, si existe, `X-SYNO-TOKEN`. Si una
llamada devuelve el código `119` (sesión inválida), el cliente se reloguea una
vez y reintenta.

## Endpoints usados

| Acción | Espacio personal | Espacio compartido |
|---|---|---|
| Listar álbumes | `SYNO.Foto.Browse.Album` (`list`) | **No disponible** (ver abajo) |
| Crear álbum | `SYNO.Foto.Browse.NormalAlbum` (`create`, `name`) | **No disponible** |
| Agregar fotos | `SYNO.Foto.Browse.NormalAlbum` (`add_item`, `id`, `item=[ids]` JSON) | **No disponible** |
| Listar carpetas | `SYNO.Foto.Browse.Folder` (`list`, `id`) | `SYNO.FotoTeam.Browse.Folder` (`list_parents` en la raíz, `list` con `id`) |
| Listar fotos | `SYNO.Foto.Browse.Item` (`list`, `folder_id`) | `SYNO.FotoTeam.Browse.Item` |

Notas importantes relevadas contra DSM 7.2:

- Las respuestas de `list` vienen en **`data.list`** (no en `data.albums`,
  `data.folders` ni `data.items`).
- `SYNO.Foto.Browse.Album` lista álbumes normales **y condicionales**
  (`type: "normal"` / `"condition"`). El cliente solo usa los normales.
- **Crear y llenar** álbumes se hace con `SYNO.Foto.Browse.NormalAlbum`
  (métodos `create` y `add_item`). No existe `SYNO.Foto.Album`.
- **El espacio compartido no expone álbumes por API** en esta versión:
  `SYNO.FotoTeam.*` tiene carpetas e ítems, pero ningún `Browse.Album` ni
  `NormalAlbum`. `t2s albums` avisa y deja esas fotos en carpetas. Si una
  versión futura de DSM agrega la API, se puede adaptar en
  `lib/src/synology/client.dart`.
- Los nombres de carpeta que devuelve `Browse.Folder` incluyen la ruta
  (`/2019/2019-07`); el cliente compara la ruta completa y, como respaldo, el
  último segmento.

Todas las llamadas van por `POST /webapi/entry.cgi` como
`application/x-www-form-urlencoded`. El cliente prueba las versiones 1 y 2 de
cada API (DSM 7 responde `104` si la versión no está soportada).

La resolución de un archivo es: ruta relativa al espacio → segmentos de carpeta
(`2019/2019-07`) → `folder_id` caminando `Browse.Folder` → `Browse.Item` con
`folder_id` → match por `filename` (y `filesize` como desempate).

## Credenciales por espacio

En Synology Photos **cada usuario solo administra su propio espacio personal**.
Por eso `t2s albums` inicia sesión una vez por espacio:

- **Personal**: se usa `dsm_user` (o `name`) de cada `[[users]]` y la contraseña
  del entorno. Variable por defecto: `T2S_PASSWORD_<NOMBRE_EN_MAYÚSCULAS>`
  (por ejemplo `T2S_PASSWORD_MATEO`), configurable con `dsm_password_env`.
- **Compartido**: `[synology].username` (idealmente admin con acceso a Photos) y
  `T2S_SYNOLOGY_PASSWORD`.
- **OTP/2FA**: `T2S_SYNOLOGY_OTP`.

Si falta una contraseña o falla el login de un espacio, ese espacio se saltea
con un warning y el resto continúa.

## Validación contra un NAS real

```bash
export T2S_SYNOLOGY_PASSWORD='...'
dart run bin/t2s.dart albums --check
```

Debe imprimir, por espacio, `login OK`, la cantidad de álbumes y de carpetas
raíz. Si aparece `104`, `102` o `103`, la versión de DSM usa otros nombres de
API/método: ajustá `lib/src/synology/client.dart` y actualizá este documento.

Chequeos útiles:

1. `--check` con el usuario admin (espacio compartido) y con un usuario común.
2. Un álbum de prueba con `--apply` y luego `--dry-run` para ver "existente".
3. Verificar que las fotos del álbum se correspondan con los archivos importados
   (por nombre y carpeta).

## Limitaciones conocidas

- **Álbumes personales**: `t2s albums` los crea con `SYNO.Foto.Browse.NormalAlbum`.
  El **espacio compartido no expone álbumes por API**: esas fotos quedan
  organizadas en carpetas por fecha y el comando lo informa con un aviso.
- **Indexación**: `albums` solo puede agregar fotos que Synology ya indexó. Las
  que faltan se reportan como "sin indexar"; reintentar con `--wait 300`.
- **Permisos**: el usuario debe tener acceso a Synology Photos; para el espacio
  compartido, rol Manager o superior según la carpeta.
- **Álbumes personales cruzados**: una foto duplicada que quedó en el espacio
  personal de otra cuenta no se puede agregar a un álbum personal (Synology no
  mezcla espacios); se avisa y se continúa.
- **API no oficial**: sin garantías entre versiones de DSM. El comando degrada
  con mensajes claros y nunca modifica archivos: solo álbumes en la base.
