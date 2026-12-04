# takeout-to-synology

Move your **Google Photos** library to **Synology Photos** — safely, with the
dates and albums intact, and with a receipt you can check afterwards.

This is a command-line tool. You copy and paste a few commands; you don't need
to know how to program.

It was built for a real family library (6 Google accounts, ~1.5 TB, one
Synology NAS), but it works the same for a single account.

---

## Why this tool exists

When you download your photos from Google (that export is called **Google
Takeout**), you get a pile of `.zip` files with folders, small `.json` files,
and photos split into "live photo" pieces. Getting that into Synology Photos
cleanly is harder than it looks:

- Google names folders differently depending on your account language
  (`Google Photos` vs `Google Fotos`), and many tools only understand English.
- Live photos come as a photo **plus** a separate video. If you import both,
  Synology shows a duplicate video.
- There is usually no way to prove that nothing was lost.

`t2s` (short for *takeout-to-synology*) fixes those three things.

> **Note:** the program's messages are in Spanish. This guide explains every
> step and what to look for in English.

## What it does

1. **Unpacks** your Takeout `.zip` files into one working folder. If it is
   interrupted, running it again continues where it stopped.
2. **Inspects** the files and shows a report: how many photos and videos, which
   dates it could recover, which live photos already contain their video, which
   files are duplicates, and which `.json` metadata files have no matching
   photo.
3. **Fixes dates and locations** by writing them into the destination copies
   (photo metadata and video metadata), using your timezone.
4. **Copies one clean copy** of each item into the right place in Synology,
   organized by year/month, without duplicates.
5. **Creates Synology albums** from your Google albums (optional; needs your
   NAS login).
6. **Verifies** that every file in its receipt exists in Synology and, if you
   want, that its content is byte-identical.
7. **Never deletes your original `.zip` files.**

## Scope and limitations

### Good to know before you start

- **This is a migration tool, not a sync tool.** It moves the library you
  exported once. It does not keep Google and Synology in sync.
- **Albums use Synology's unofficial web API.** A future DSM version could
  change it. `t2s albums --check` tells you in seconds if something is off. If
  the album step fails, your files are still safe — only albums are affected.
- **Synology must finish indexing before albums can be filled.** If a photo is
  not indexed yet, the tool reports it as "not indexed" and you can retry with
  `--wait 300`.
- **Shared Space albums are not available through the API** on current DSM
  versions. Photos routed to `shared_root` stay organized in date folders;
  `t2s albums` reports this as a warning. Personal albums are created normally.
- **Each personal Synology space needs its own DSM login.** An administrator
  cannot add photos to another person's *personal* albums (Synology limitation).
- **Merging a missing video into a photo is not implemented yet** (the `mux`
  option). Pairs without an embedded video are imported as separate photo +
  video.
- **Writing photo metadata needs `exiftool`.** It is included in the Docker
  image. On your computer, install it with `brew install exiftool` (macOS) or
  `sudo apt install libimage-exiftool-perl` (Linux/Ubuntu). Without it, use
  `migrate --no-normalize` (dates are still used for folder names and file
  dates, but not written inside the photo).
- **HEIC and RAW files are copied as they are.** Whether Synology can display
  them depends on your DSM version.
- **No web interface.** It is a command-line tool only.
- **Large libraries take hours.** Hashing and copying ~1.5 TB takes time.
  That's normal. You can stop it and run it again; it will not duplicate.
- **Only the two Synology Photos roots are visible to the app:**
  `/home/<user>/Photos` (personal) and `/photo` (shared). Point `home` and
  `shared_root` there.
- **Self-signed certificates**: for a home NAS, set `verify_tls = false` in
  the config.
- **A photo that ended up in another family member's personal space cannot be added to your personal albums** (Synology keeps personal spaces separate).
  The tool reports a warning and continues.
- **Prebuilt binaries**: Linux x64, macOS Apple Silicon, Windows x64. On an
  Intel Mac or ARM NAS, build the Docker image locally (or build from source).

## Before you start

- [ ] Your Google Takeout `.zip` files (see Step 1).
- [ ] A Synology NAS with **Synology Photos** enabled (DSM 7.x).
- [ ] Enough disk space: the unpacked working copy (~same size as the Takeout)
      **plus** the final copy inside Synology.
- [ ] `exiftool` (or the Docker image, which includes it).
- [ ] Your timezone name, for example `America/Argentina/Buenos_Aires` or
      `Europe/Madrid`. This keeps times from shifting by a few hours.
- [ ] For the album step only: a DSM user with access to Synology Photos.

> **Keep your original `.zip` files** until you are happy with the result.
> `t2s` never touches them, but they are your only source of truth.

## Install

### Option 1 — Download the ready-to-use program (easiest)

Open the [Releases page](https://github.com/MateoManolio/takeout-to-synology/releases)
and download the file for your system:

| System | File |
|---|---|
| Linux (most NAS, PCs) | `t2s-linux-x64` |
| macOS (Apple Silicon: M1/M2/M3…) | `t2s-macos-arm64` |
| Windows 64-bit | `t2s-windows-x64.exe` |

Then:

- **macOS / Linux:** open a terminal in the download folder and run:
  ```bash
  chmod +x t2s-macos-arm64        # or t2s-linux-x64
  xattr -d com.apple.quarantine t2s-macos-arm64   # macOS only, if macOS blocks it
  ./t2s-macos-arm64 --version
  ```
- **Windows:** double-click `t2s-windows-x64.exe` (or run it from PowerShell).
  If Windows SmartScreen warns you, choose "More info → Run anyway".

### Option 2 — Docker (recommended when running on the NAS)

The image includes the program **and** `exiftool`. It is built automatically
for **Linux x64**:

```bash
docker pull ghcr.io/mateomanolio/takeout-to-synology:latest
docker run --rm ghcr.io/mateomanolio/takeout-to-synology:latest --version
```

If the package is private, make it public in the repository's package settings
(one time), or log in to GHCR first with a GitHub token.

On an **ARM NAS** (or if you prefer not to use the published image), build it
locally — the Dockerfile uses the official Dart image, which is available for
ARM too:

```bash
git clone https://github.com/MateoManolio/takeout-to-synology.git
cd takeout-to-synology
docker build -t t2s .
docker run --rm t2s --version
```

### Option 3 — Build from source (developers)

You need Dart 3.5+.

```bash
git clone https://github.com/MateoManolio/takeout-to-synology.git
cd takeout-to-synology
dart pub get
dart run bin/t2s.dart --version
```

## Quick start

For the impatient, this is the whole trip:

```bash
t2s ingest    --source ~/Downloads/takeout --staging ~/takeout-work
t2s scan      --source ~/takeout-work --report scan.json
t2s migrate   --config t2s.toml            # rehearsal, changes nothing
t2s migrate   --config t2s.toml --apply    # real copy
t2s verify    --config t2s.toml --deep     # did everything arrive?
```

If you run it on the NAS with Docker or Container Manager, the same flow is a
single command:

```bash
t2s pipeline --config t2s.toml --apply --deep --albums --wait 300
```

It unpacks each account's zips (if configured), copies, verifies and creates
albums in order. See [Run everything with Container Manager](#run-everything-with-container-manager-no-commands).

The rest of this page explains each step, what to expect, and how to go back
safely.

## Step by step

### Step 1 — Export your photos from Google

1. Go to [takeout.google.com](https://takeout.google.com/).
2. Click **Deselect all**, then select **Google Photos** only.
3. Create the export and download **all** the `.zip` files.
4. Put every `.zip` in one folder, for example `~/Downloads/takeout`.
   Don't rename them. Don't unzip them by hand — `t2s` can do it (and if you
   already unzipped them, that works too; just skip Step 2 and point the next
   steps at the folder that contains `Takeout/`).

Google can take hours or days to prepare a large export. That's normal.

### Step 2 — Unpack the `.zip` files (ingest)

```bash
t2s ingest --source ~/Downloads/takeout --staging ~/takeout-work
```

**What it does:** unpacks every `.zip` into the working folder (`staging`),
merges parts of the same album that Google split across zips, and remembers
which zips are already done.

**What to expect:** a line per zip and a summary like
`Entradas: 12345 extraídas, 0 ya existían, 0 renombradas, 0 errores`.

**If it stops or you cancel it:** run the same command again. It continues
where it stopped and does not repeat finished work. This is safe.

### Step 3 — Look before you leap (scan)

```bash
t2s scan --source ~/takeout-work --report scan.json
```

**What it does:** reads everything and prints a friendly inventory. It **does
not** write anything to Synology. You can run it as many times as you want.

You will see, in plain numbers:

- photos and videos found;
- where each date came from (metadata file, file name, file date, or unknown);
- years and how folders were classified (year folders vs albums);
- live photo pairs and how many already have the video inside;
- exact duplicates (same file repeated in a year folder and in albums);
- "variants" (same file name, different content, e.g. original vs edited);
- orphan `.json` files with no matching photo.

**What to expect:** counts that match your library. If a large part has no
date, or folders look wrong, stop and check before migrating.

> Tip: the JSON report (`scan.json`) has the full list if you need to inspect
> individual files. `scan` is also useful to estimate time and space.

### Step 4 — Tell `t2s` where things go (configuration)

Create a file called `t2s.toml` next to where you run the commands. Start from
[`examples/t2s.example.toml`](examples/t2s.example.toml). The smallest useful
version for one person is:

```toml
tz = "America/Argentina/Buenos_Aires"
folder_template = "{yyyy}/{yyyy-MM}"

[[users]]
name = "mateo"
takeout = "/Users/mateo/takeout-work"
home = "/volume1/homes/mateo/Photos"
```

In plain words:

- `tz`: the timezone where the photos were taken. Dates are written in this
  timezone.
- `folder_template`: how folders are created **inside** the Synology Photos
  root (the `home` path). Tokens:

  | Token | Meaning | Example |
  |---|---|---|
  | `{yyyy}` | year | `2019` |
  | `{yyyy-MM}` | year-month | `2019-07` |
  | `{mm}` or `{MM}` | month | `07` |
  | `{dd}` or `{DD}` | day | `14` |
  | `{album}` | album name (sanitized) | `Vacaciones` |
  | `flat` | no subfolders | |

  Examples: `{yyyy}/{yyyy-MM}` → `2019/2019-07`;
  `{yyyy}/{MM}/{dd}` → `2019/07/14`; `flat` → all files in the root.

  **How does this look in Synology?** Synology Photos always shows a
  chronological timeline, regardless of the folder layout. The folders you
  choose are what you see in **File Station** and in the **Folders** view of
  Synology Photos. So the layout is for physical organization and backups; the
  timeline comes from the dates `t2s` writes. `{album}` only makes sense in
  "folder mode": a photo that belongs to several albums uses the first album
  name.

- Each `[[users]]` block is one Google account:
  - `zips` (optional): folder with that account's Takeout `.zip` files. When
    set, `t2s pipeline` unpacks it automatically.
  - `takeout`: the working folder from Step 2 (or the folder where you
    unzipped by hand).
  - `home`: that person's personal Synology Photos folder.

Optional extras (see the example file for comments):

```toml
motion_policy = "detect"       # skip the duplicate video of live photos
duplicate_videos = "archive"   # move it to <staging>/.t2s/duplicate-videos/
shared_root = "/volume1/photo"
shared_albums = ["Vacaciones*", "Navidad"]
```

- **`shared_albums`**: album names (wildcards `*` and `?` allowed) whose photos
  should go to the **shared** space (`/photo`) instead of a personal space.
- **`duplicate_videos`**: what to do with the extra video file of a live photo.
  `archive` keeps it in a side folder, `purge` deletes it, `keep` leaves it.
  This only happens in the working folder, and only with `--apply`.

### Step 5 — Rehearsal (dry run, changes nothing)

```bash
t2s migrate --config t2s.toml
```

**What it does:** plans the whole migration and prints it, without touching
Synology. This is your chance to catch mistakes.

For each account you'll see a line like:

```
[mateo] /Users/mateo/takeout-work → /volume1/homes/mateo/Photos
  Importar: 1200 · Ya existen: 0 · Duplicadas: 0 · Motion suelto: 12 · Errores: 0
```

and a few sample destinations:

```
  Takeout/Google Photos/Photos from 2019/IMG_1234.jpg → /volume1/.../2019/2019-07/IMG_1234.jpg
```

**What to check:** the destination paths look right, the numbers make sense,
and there are no errors. `Duplicadas` appears when the same photo is already
in another family member's space (the first account in the config wins).

### Step 6 — Copy for real (migrate)

```bash
t2s migrate --config t2s.toml --apply
```

**What it does:** copies each photo/video once, writes the correct dates (and
GPS when available) into the **copies**, and records everything in a receipt
(`manifest`) inside the destination.

**Safety:**

- It never deletes your Google Takeout zips.
- It never modifies your original working folder (except the optional live
  photo video cleanup described above).
- If it is interrupted, run the same command again: already-copied files are
  detected and skipped.

**Time:** several hours for large libraries. Progress is printed along the
way. You can also increase parallelism with `--concurrency 8` if your NAS and
disks can handle it.

> If you don't have `exiftool`, run `migrate --apply --no-normalize`. The copy
> still happens; only the in-file dates are skipped.

### Step 7 — Create albums in Synology (optional)

Wait until Synology Photos has **indexed** the new files (you can see them in
the app). Then:

```bash
export T2S_SYNOLOGY_PASSWORD='your-admin-password'   # shared space
export T2S_PASSWORD_MATEO='mateo-password'           # one per personal account
export T2S_SYNOLOGY_OTP='123456'                     # only if 2FA is on

t2s albums --check          # login test, reads only
t2s albums                  # dry run: what would be created/added
t2s albums --apply --wait 300
```

**What it does:** creates the albums that exist in your Google export and adds
the matching photos to them. Albums in Synology are not folders; they live in
Synology's database, which is why the tool uses the API.

- **Personal albums** are created and filled with
  `SYNO.Foto.Browse.NormalAlbum`.
- **The Shared Space does not expose albums through the API** on current DSM
  versions: photos routed to `shared_root` stay in their date folders, and the
  command prints a warning for that space. Personal albums are unaffected.
- `--check` only logs in and reads. If something is wrong with credentials or
  the DSM version, you'll see it here.
- `--wait 300` waits up to 5 minutes for Synology to index photos that are not
  visible yet.
- If one account fails, the others continue.

**Which URL and user should I use?**

```toml
[synology]
url = "https://192.168.0.88:5001"   # your NAS IP
username = "admin"
verify_tls = false                   # self-signed certificate at home
```

- **URL**: `https://<NAS-IP>:5001` (recommended) or `http://<NAS-IP>:5000`.
  Use the NAS LAN IP, not `localhost` (especially from a container).
- **username**: the DSM user that will create albums in the **shared** space
  (usually an admin). Each personal space uses its own DSM login
  (`dsm_user` / `T2S_PASSWORD_<NAME>`).
- **2FA is optional.** If it is off (most home setups), you don't need
  `T2S_SYNOLOGY_OTP`. If it is on, set the current code before running.
- If you don't care about albums, skip the `[synology]` section and this step.
  Everything else works without it.

> Quick test: `t2s albums --check` should show
> `OK: N álbumes, M carpetas raíz` for each space. If it returns `400`, `403`
> or `404`, the error message says which credential or 2FA setting to fix.

### Step 8 — Prove nothing was lost (verify)

```bash
t2s verify --config t2s.toml
t2s verify --config t2s.toml --deep --report verify.json
```

**What it does:**

- checks that every file in the receipt exists in Synology and has the
  expected size;
- with `--deep`, also compares a content fingerprint (SHA-256);
- checks that every photo in the working folder was recorded as imported,
  duplicated, or intentionally skipped (live photo video).

**What to expect:** `Resultado: OK`. If something is missing, running
`migrate` again re-imports what is missing.

Exit codes: `0` = all good, `2` = something needs attention (read the summary),
`1` = the command could not run (bad path, typo, etc.).

### Step 9 — Final visual check

Open Synology Photos and:

- check the timeline: old and new photos in the right years;
- open a live photo: it should play with sound (tap the live icon);
- open a few albums: the right photos are in them;
- check a photo with GPS: the map/location should be right.

Keep the original `.zip` files for a few months. Disk space is cheap; peace of
mind is cheaper.

## Run everything with Container Manager (no commands)

If you use Synology's **Container Manager**, you can run the whole migration as
a **Project** and just press Start:

1. Create `/volume1/docker/t2s/` and copy there:
   - your `t2s.toml` (start from
     [`examples/t2s.synology.toml`](examples/t2s.synology.toml));
   - the [`compose.yaml`](compose.yaml) file.
2. In Container Manager: **Project → Create**:
   - **Project path**: `/volume1/docker/t2s`
   - **Source**: *Create docker-compose.yml* → paste `compose.yaml`
3. Set the environment variables (or provide a `.env` file next to the
   compose file): DSM passwords and, if needed, the OTP code.
4. Adjust the volume paths in the YAML to your real folders (takeout, NAS).
   **Important:** the paths inside `t2s.toml` are seen **inside the container**.
   If your config uses `/volume3/homes/Mateo/Takeout` and
   `/volume2/Migracion/mateo`, those host folders must be mounted at the same
   paths in the compose file (`- /volume3:/volume3`, `- /volume2:/volume2`).
5. Start the project and open its **logs**. It runs once and exits.

The container runs:

```
t2s pipeline --config /config/t2s.toml --log-file /logs/pipeline.log \
  --apply --deep --albums --wait 300
```

In order, it:

1. unpacks each account's zips (if `zips` is set in `[[users]]`);
2. copies everything to Synology (resumable);
3. verifies the result;
4. creates albums if Synology finished indexing.

**If it stops or says "not indexed":** start the project again. It resumes,
does not duplicate anything, and albums are retried.

**Logs:** Container Manager sometimes fails to open the Log tab for project
containers (it shows `No such container` even though the container is running).
The pipeline also writes everything to
`/volume1/docker/t2s/logs/pipeline.log` — open that file in **File Station →
Text Editor** to follow progress. It appends on every run, so you keep the full
history. If you prefer the terminal: `sudo docker ps` and
`sudo docker logs -f <container>`.

**Image:** it is published automatically to
`ghcr.io/mateomanolio/takeout-to-synology:latest` on every push to `main` and
on version tags. If Container Manager says the image cannot be pulled, make the
package public once (repository → Packages → package settings → visibility) or
log in to `ghcr.io` from Container Manager.

Prefer plain Docker? The same thing in one command:

```bash
docker run --rm \
  -v /volume1:/volume1 \
  -v /volumeUSB1/takeout:/takeout \
  -v /volume1/docker/t2s:/config:ro \
  -e T2S_SYNOLOGY_PASSWORD='...' \
  -e T2S_PASSWORD_MATEO='...' \
  ghcr.io/mateomanolio/takeout-to-synology:latest \
  pipeline --config /config/t2s.toml --apply --deep --albums --wait 300
```

Notes:

- Mount the folder that contains your working copy and the Synology Photos
  folders.
- Pass DSM passwords through environment variables, never inside the config
  file.
- If you set `owner` in `[[users]]`, the container (running as root) will fix
  file ownership after copying, so Synology sees the files as belonging to the
  right user.
- Running on the NAS is much faster than copying over SMB.

## Family setup (several accounts)

Add one `[[users]]` block per Google account, **in priority order**:

```toml
[[users]]
name = "mateo"
takeout = "/volume1/takeout/mateo"
home = "/volume1/homes/mateo/Photos"

[[users]]
name = "ana"
takeout = "/volume1/takeout/ana"
home = "/volume1/homes/ana/Photos"
```

How duplicates are handled:

- The same photo often appears in several family accounts. `t2s` keeps **one**
  copy: the first account that has it wins (config order).
- The other accounts still record the photo in their receipt, so album
  membership is not lost for the shared space.
- Photos from `shared_albums` go to `shared_root` instead of a personal space.

For the album step, each person needs their DSM credentials:

```toml
[[users]]
name = "mateo"
takeout = "/volume1/takeout/mateo"
home = "/volume1/homes/mateo/Photos"
dsm_user = "mateo"
dsm_password_env = "T2S_PASSWORD_MATEO"
```

## Troubleshooting

| Problem | What to do |
|---|---|
| `exiftool no está instalado` | Install `exiftool`, use Docker, or add `--no-normalize` to `migrate` |
| `No se encontró una estructura de Google Photos` | Point `--source` at the folder that contains `Takeout/` (or the unzipped `Google Photos` folder) |
| `No se pudo crear el destino` | Check the path and permissions; optionally set `on_missing_dest = "warn"` and `fallback_dest` |
| `verify` reports missing files | Run `migrate` again; it re-imports only what is missing |
| Albums say "not indexed" | Wait for Synology to index and retry with `--wait 300` |
| `albums --check` returns `400` | Wrong username or password |
| `albums --check` returns `403` | 2FA is on: export `T2S_SYNOLOGY_OTP` |
| `albums --check` returns `105` | That DSM user has no access to Synology Photos |
| Dates are off by a few hours | Fix `tz` in the config and migrate those files again |
| Two videos for one live photo | Check `motion_policy` / `duplicate_videos`; the extra video should be skipped/archived |
| Container Manager says `No such container` when opening Logs | Known Container Manager UI bug for project containers; the container keeps working. Open `/volume1/docker/t2s/logs/pipeline.log` in File Station, or use `sudo docker logs -f <name>` |
| Docker build fails on an ARM NAS | `dart:stable` supports ARM; build the image directly on the NAS |

## Command reference

All commands accept a global `--log-file <path>` option that duplicates the
output to a file (useful for Docker/Container Manager and long runs).

| Command | What it does | Changes files? |
|---|---|---|
| `t2s ingest --source <zips> --staging <dir>` | Unpack Takeout zips (resumable) | Working folder |
| `t2s scan --source <dir> [--report <json>]` | Inventory and report | No |
| `t2s migrate --config <file> [--apply]` | Plan (`--apply` = copy) | Synology + working folder (motion cleanup) |
| `t2s albums [--check] [--apply] [--wait N]` | Create/fill Synology albums | Synology albums (not files) |
| `t2s verify --config <file> [--deep]` | Check receipt vs Synology vs source | No |
| `t2s pipeline --config <file> [--apply] [--albums]` | The whole flow in order (for Docker/Container Manager) | Synology + working folder |
| `t2s normalize --source <dir> [--apply]` | Write dates/GPS in place | Working folder |
| `t2s version` | Show version | No |

> `normalize` is for advanced use. Don't run it on the working folder before
> `migrate`: changing files can break duplicate detection. `migrate` already
> normalizes the copies it makes.

## More documentation

- [`docs/CHECKLIST.md`](docs/CHECKLIST.md) — detailed migration checklist
  (Spanish).
- [`docs/SYNOLOGY-API.md`](docs/SYNOLOGY-API.md) — the unofficial API endpoints
  used by `albums` and how to validate them (Spanish).
- [`docs/SPEC.md`](docs/SPEC.md) — functional specification (Spanish).
- [`docs/PLAN.md`](docs/PLAN.md) — design decisions and roadmap (Spanish).
- [`AGENTS.md`](AGENTS.md) — repository rules and context for contributors
  (Spanish).

## Project status

The main migration flow is implemented and tested (149 automated tests, plus a
real-data check of live photos). The Synology album API is unofficial: run
`t2s albums --check` against your NAS before relying on it. The
`mux` option (merging a missing video into its photo) is the main known gap.

## License and credits

MIT. See [LICENSE](LICENSE).

This project would not exist without:

- [gpth / GooglePhotosTakeoutHelper](https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper)
  (Apache-2.0) — parsing ideas for Takeout, dates and sidecars.
- [MotionPhoto2](https://github.com/PetrVys/MotionPhoto2) (MIT) — reference for
  live photo muxing (not used at runtime yet).
