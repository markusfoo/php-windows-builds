# PHP Windows Builds

Universal automated Windows builds of PHP — **any version, any [`php/php-src`](https://github.com/php/php-src) ref** — with a **full, verified extension set** (sodium, gd, curl, intl, mbstring, pgsql, ldap, …), plus patched Imagick and legacy `ext/mysql` extensions that follow whichever PHP you build.

Thread Safe (ZTS) for Apache mod_php / XAMPP. x64 + x86, each also as an AVX2-optimized build.

> **History.** The repository started as `php86-windows-builds` (PHP 8.6.0-dev snapshots). On **2026-09-26** `php/php-src` master moved to **8.7.0-dev**, so it was renamed to `php-windows-builds` and made version-agnostic. Old URLs redirect automatically. Details in the [changelog](#changelog).

## 1. PHP distributions — any php/php-src ref

Workflow: [`build-php-dev-latest`](.github/workflows/build-php-dev-latest.yaml) → Actions → **Build PHP TS Windows VS18** → Run workflow.

| Input | Default | Meaning |
|---|---|---|
| `php_ref` | `master` | branch (`master`, `PHP-8.6`), tag (`php-8.6.1RC1`) or commit SHA |
| `php_version` | `auto` | label for artifacts/release; `auto` = detected from `main/php_version.h` of the source actually built, so a build can never be mislabeled |
| `include_avx2` | `true` | also build AVX2 binaries (Intel Haswell 2013+, AMD Ryzen 2017+) |
| `include_x86` | `true` | also build 32-bit variants |
| `extension_profile` | `full` | `full` = the verified extension set below; `minimal` = the exact configure line used before 2026-12-11 |
| `publish_release` | `true` | create the GitHub Release (switch off for test builds; artifacts are still uploaded) |
| `build_imagick` | `true` | after publishing, dispatch [`build-imagick`](#2-imagick-extension--patched-follows-any-php--86) against the new release |

Variants: **x64**, **x86**, **x64-AVX2**, **x86-AVX2**, plus an x64 **devel pack** (headers, `.lib`, `phpize.bat`) for building PECL extensions.

### Extension set

The set is defined in one file, [`.github/php-build/extensions.json`](.github/php-build/extensions.json) (profiles `full` and `minimal`). Core modules (`date`, `hash`, `json`, `pcre`, `spl`, `standard`, `session`, `dom`, `simplexml`, `xml*`, `tokenizer`, `mysqlnd`, `phar`, `opcache`, …) are always built in.

| Extension | Type | Class | Purpose |
|---|---|---|---|
| `bcmath` | static | required | arbitrary-precision math |
| `calendar` | static | required | calendar conversion |
| `ctype` | static | required | character-class checks |
| `pdo` | static | required | PDO core |
| `libxml` | static | required | XML engine for dom/simplexml/xsl |
| `zlib` | static | required | gzip / deflate |
| `iconv` | static | required | charset conversion |
| `mbstring` | shared | required | multibyte strings + mbregex |
| `curl` | shared | required | cURL (HTTPS, HTTP/2) |
| `openssl` | shared | required | TLS, crypto (+ argon2 when OpenSSL ≥ 3.2) |
| `sodium` | shared | required | libsodium: secretbox, ed25519, argon2 |
| `gd` | shared | required | images: PNG, JPEG, GIF, WebP, BMP, FreeType (+ AVIF/HEIF/JXL/TIFF when libs are present) |
| `intl` | shared | required | ICU internationalization |
| `zip` | shared | required | ZipArchive |
| `fileinfo` | shared | required | MIME detection |
| `exif` | shared | required | image metadata |
| `ftp` | shared | required | FTP client |
| `gettext` | shared | required | translations |
| `mysqli` | shared | required | MySQL (mysqlnd) |
| `pdo_mysql` | shared | required | PDO MySQL driver |
| `pdo_sqlite` | shared | required | PDO SQLite driver |
| `sqlite3` | shared | required | SQLite3 class |
| `soap` | shared | required | SOAP client/server |
| `sockets` | shared | required | low-level sockets |
| `shmop` | shared | required | shared memory |
| `xsl` | shared | required | XSLT |
| `bz2` | shared | required | bzip2 |
| `com_dotnet` | shared | required | COM / .NET (Windows) |
| `gmp` | shared | optional | GNU MP big numbers |
| `ldap` | shared | optional | LDAP |
| `pgsql` | shared | optional | PostgreSQL |
| `pdo_pgsql` | shared | optional | PDO PostgreSQL driver |
| `odbc` | shared | optional | ODBC |
| `pdo_odbc` | shared | optional | PDO ODBC driver |
| `tidy` | shared | optional | HTML Tidy |
| `enchant` | shared | optional | spell checking |
| `ffi` | shared | optional | foreign function interface |
| `dba` | shared | optional | DBA (+ qdbm, lmdb handlers) |
| `snmp` | shared | optional | SNMP |
| `pdo_firebird` | shared | optional | PDO Firebird driver |
| `sysvshm` | shared | optional | SysV shared memory |

*required* — the build **fails** if it is missing or does not work. *optional* — built when its dependency libraries exist, reported either way, never fails the build.

### Why the extensions are verified

On Windows `configure.js` does **not** fail when an extension's dependency is missing — it prints a `WARNING` and silently drops the extension. A build can therefore "succeed" and ship without sodium or gd. The workflow makes this loud:

1. the configure line is generated from `extensions.json`;
2. configure's *Enabled extensions* table is parsed; a missing **required** extension fails the job immediately, with the related warnings in the message;
3. if `nmake` fails **only** inside optional extensions, they are dropped and the build is retried (up to 5 attempts); an error in the core or a required extension is never forgiven;
4. the **packaged** `php.exe` runs [`smoke-extensions.php`](.github/php-build/smoke-extensions.php): sodium encrypts and signs, gd encodes PNG/JPEG/GIF, zip round-trips, xsl transforms, … Any required failure fails the job; the table goes to the job summary;
5. helper logic is covered by [`selftest.ps1`](.github/php-build/selftest.ps1), which runs first in CI so mistakes fail in seconds, not after the compile.

### Each zip is a ready-to-use distribution

- `php.exe`, `php-cgi.exe`, `phpdbg.exe`
- `php8ts.dll` (Thread Safe engine), `php8apache2_4.dll` (Apache 2.4 module)
- `ext\*.dll` — the shared extensions from the table
- dependency DLLs (libsodium, libcrypto, libssl, icu, libpq, …) next to `php.exe`
- **`php.ini-full`** — `php.ini-development` with `extension_dir` set and **every shipped extension enabled**; plus `php.ini-development` / `php.ini-production`
- **`EXTENSIONS.md`** — the verified report of this exact build

**Compiler:** Visual Studio 2024 (VC18) on a `windows-2025` runner. **Build type:** Thread Safe (ZTS).

### XAMPP installation

1. Download `x64-AVX2.zip` for best performance on modern CPUs
2. Stop Apache
3. Replace `php8ts.dll`, `php8apache2_4.dll`, `php.exe`, `ext\` **and the dependency DLLs** in `C:\xampp\php\`
4. Use `php.ini-full` as a starting `php.ini`, or enable only what you need (`extension=sodium`, …)
5. Start Apache, verify with `C:\xampp\php\php.exe -m`

---

## 2. Imagick extension — patched, follows any PHP ≥ 8.6

Workflow: [`build-imagick`](.github/workflows/build-imagick.yaml). Builds `php_imagick.dll` (x64, Thread Safe + Non-Thread Safe, each ± AVX2).

- **TS variant** — compiled against a PHP release from this repository, selected by `php_release`: `latest` *(default)*, a series (`8.6`, `8.7`) or an exact tag. Labels derive from the release actually used. Runs automatically after a PHP release when `build_imagick` is on.
- **NTS variant** — compiled against an official [windows.php.net](https://windows.php.net) build. `qa_version` defaults to `auto`: the newest *complete* official build of `qa_series` (default `8.6`), looked up in QA and `/releases` (GA beats RC). An exact version such as `8.6.1RC1` can be pinned.

If TS and NTS end up on different series, the release is an explicit **multi-version** release and every asset carries its version.

**Bundled into the PHP zips (`repack_php`, default on):** after the TS build, the job `repack-php` adds the fresh `ext\php_imagick.dll` and the ImageMagick DLLs to the **x64** and **x64-AVX2** zips of the PHP release it was compiled against, enables `extension=imagick` in `php.ini-full`, **load-tests it with that zip's own `php.exe`** (creates an image and encodes a PNG) and only then replaces the asset in the release. A DLL that does not match its `php8ts.dll` therefore cannot ship. x86 zips do not contain Imagick (there is no x86 Imagick build).

> **Never mix versions.** `php_imagick.dll` is bound to the exact `php8ts.dll` it was built against. A DLL from an older nightly fails with *"The procedure entry point `core_globals_offset` could not be located…"* because php-src master changed how ZTS globals are accessed (module API `20260925` → `20261113`). Use the Imagick that is bundled in your PHP zip, or the one from the Imagick release of the same day.

**Why a patch:** PHP 8.6 made `zend_is_callable()` a non-exported inline function; Imagick DLLs for ≤ 8.5 fail at load with *“procedure entry point `zend_is_callable` could not be located”*. The vendored source (`vendor/imagick-patched.zip`) uses the still-exported `zend_is_callable_ex` — one fix for 8.6, 8.7, …; the workflow verifies the patch before compiling. For PHP 8.7 headers the TS build also injects `/std:c17` (Zend requires C11).

**How the TS variant stays ABI-correct:** PHP checks `ZEND_MODULE_API_NO` at load. The official devel pack is used only as tooling base (`script/`, `phpize.bat`); **`include/` and `lib/`** are overlaid from this repository's devel pack, so headers and `php8ts.lib` always match the binary. A load test (`php.exe -d extension=php_imagick.dll`) fails loudly on any mismatch.

---

## 3. MySQL extension (legacy ext/mysql) — patched, follows any PHP ≥ 8.6

Workflow: [`build-mysql`](.github/workflows/build-mysql.yaml). Builds `php_mysql.dll` — the classic `mysql_*` API ([php/pecl-database-mysql](https://github.com/php/pecl-database-mysql)) — x64, TS + NTS, with the same `php_release` / `qa_version` / `qa_series` selection as Imagick. No AVX2 variants: the DLL is pure C and ABI-identical across AVX2/standard builds.

PHP 8.7 removed the mysqlnd reverse API (php/php-src PR #21409), so every older `php_mysql.dll` fails with *“Entry Point Not Found: `mysqlnd_reverse_api_register_api`”* and takes Apache down. The vendored source (`vendor/mysql-patched.zip`) fixes four upstream API removals:

| Upstream change | Patch |
|---|---|
| 8.7 removed the mysqlnd reverse API | registration guarded with `#if PHP_VERSION_ID < 80700` |
| `zval_dtor()` removed (8.6 + 8.7) | `zval_ptr_dtor()` |
| `zend_exception_get_default()` removed (8.6 + 8.7) | `zend_ce_exception` |
| `php_get_current_user()` returns `zend_string*` (8.6 + 8.7) | `ZSTR_VAL(...)` |

For PHP ≥ 8.7 targets the workflow also checks via `dumpbin` that the DLL imports no `mysqlnd_reverse_api_*` symbol.

---

## Workflows

| Workflow | Builds | Output |
|---|---|---|
| `build-php-dev-latest` | full PHP distro, any ref, verified extension set | GitHub Release (zips + devel pack) |
| `build-imagick` | patched `php_imagick.dll` — TS from own releases, NTS from official builds | GitHub Release |
| `build-mysql` | patched `php_mysql.dll` (legacy ext/mysql) | GitHub Release |

## Repository layout

| Path | Purpose |
|---|---|
| `.github/workflows/` | the three workflows above |
| `.github/php-build/extensions.json` | extension set (single source of truth) |
| `.github/php-build/smoke-extensions.php` | runtime checks on the packaged PHP |
| `.github/php-build/selftest.ps1` | self-tests of the build helpers |
| `.github/php-build/release-body.md.tpl` | release notes template |
| `.github/scripts/php-build.ps1` | configure-line builder, configure/nmake verification, `php.ini-full` |
| `.github/scripts/php-official.ps1` | picks the newest complete official php.net build; download with retry |
| `vendor/` | patched Imagick and ext/mysql sources |

## Source

- PHP source: [php/php-src](https://github.com/php/php-src) · PHP SDK: [php/php-sdk-binary-tools](https://github.com/php/php-sdk-binary-tools)
- Imagick: [Imagick/imagick](https://github.com/Imagick/imagick) (patched, vendored)
- Ubuntu .deb builds: [markusfoo/php-apt-builder](https://github.com/markusfoo/php-apt-builder)

## Changelog

### 2026-12-29 — fix: release descriptions were collapsed into one line (Imagick repack job)

- Symptom: the GitHub Release description lost all line breaks — `# PHP …| Field | Value ||---|---|…## Downloads…` rendered as one giant heading, tables and lists were raw text. Only the *Imagick is bundled* note at the end was formatted correctly
- Root cause: **not** `softprops/action-gh-release`, **not** the template and **not** `smoke-extensions.php` — the description is generated correctly by the PHP build. The chained `build-imagick` → `repack-php` job then appends the Imagick note: it read the body with `$body = gh release view … --jq .body`. In PowerShell native command output is an **array of lines**; `$body + $note` made a longer array and `Set-Content -NoNewline` wrote the elements **without any separator**, gluing the original description into a single line (the note, a plain string with `` `n ``, kept its breaks — which is exactly what the broken releases look like)
- Fix: the lines are joined back with `` "`n" `` before appending, and the job now re-reads the description after `gh release edit` and **fails if it lost lines**
- Already published releases with a collapsed description were regenerated from the release template and the `EXTENSIONS.md` inside their x64 zip

### 2026-12-12 — Imagick is bundled into the PHP zips (fixes "Entry Point Not Found: core_globals_offset")

- Symptom (XAMPP-Lite 8.7.0): `httpd.exe - Entry Point Not Found … core_globals_offset could not be located … php_imagick.dll`
- Root cause: the DLL in use was built on 2026-11-21 against an older php-src master (module API `20260925`). Current master (`20261113`) no longer exports `core_globals_offset` from `php8ts.dll` (only `core_globals_id`), so the old DLL cannot load. Verified by reading the PE import/export tables and the `API…,TS,VS18` build-id strings of the released binaries: the Imagick built on 2026-12-11 matches the new PHP exactly and imports nothing that `php8ts.dll` does not export
- Fix: new job `repack-php` in `build-imagick.yaml` (input `repack_php`, default on) puts the matching `php_imagick.dll` + ImageMagick DLLs into the x64 and x64-AVX2 PHP zips of the release, enables it in `php.ini-full`, load-tests it with the zip's own `php.exe` and republishes the asset with the same name. Never replaces a DLL PHP already ships; fails (and leaves the zip untouched) when Imagick does not load
- PHP release notes mention that Imagick is bundled
- `php.ini-full` now leaves **`snmp` commented out**: net-snmp creates `c:\usr\...` and prints MIB warnings on every PHP start. The DLL is still shipped; uncomment `;extension=snmp` if you need it
- The Imagick row in `EXTENSIONS.md` now contains only the ImageMagick version (stdout), not startup noise from other libraries

### 2026-12-11 — full verified extension set (sodium, gd, curl, …), commit field fix, README rewrite

- **Problem:** the PHP distribution was configured with ~25 options and shipped only 6 extension DLLs (`com_dotnet`, `fileinfo`, `gd`, `intl`, `openssl`, `zip`) — no sodium, pgsql, ldap, gmp, … Several others (curl, mbstring, mysqli, …) were compiled statically into `php8ts.dll`, so they could not be switched off or replaced either
- **Root cause of silent losses:** on Windows `configure.js` does not fail when an extension's dependency library is missing; it prints `WARNING: … not enabled; libraries and headers not found` and drops the extension while the build stays green
- **Extension set** moved into one file, `.github/php-build/extensions.json` (profiles `full` / `minimal`): 41 extensions — 28 *required* (bcmath, calendar, ctype, pdo, libxml, zlib, iconv, mbstring, curl, openssl, **sodium**, **gd**, intl, zip, fileinfo, exif, ftp, gettext, mysqli, pdo_mysql, pdo_sqlite, sqlite3, soap, sockets, shmop, xsl, bz2, com_dotnet) and 13 *optional* (gmp, ldap, pgsql, pdo_pgsql, odbc, pdo_odbc, tidy, enchant, ffi, dba, snmp, pdo_firebird, sysvshm). Like the official php.net layout, 34 of them are **shared** (`ext\php_*.dll`), 7 static. All option names and module names were validated against `config.w32` of php-src master
- **Verification** (new `.github/scripts/php-build.ps1`): configure's *Enabled extensions* table is parsed and a missing required extension fails the job; if `nmake` fails only inside optional extensions they are dropped and the build retries (≤ 5 attempts), while a core/required error is never forgiven; the packaged `php.exe` then runs `smoke-extensions.php` (real sodium encryption/signing/argon2, gd PNG/JPEG/GIF encoding, zip/sqlite/xsl round trips, …). Helper logic is covered by `selftest.ps1`, run first in CI. The retry/failure control flow was also exercised locally against an emulated SDK starter (optional failure → dropped and green; required extension missing → red; required compile error → red)
- New in every zip: `phpdbg.exe`, **`php.ini-full`** (all shipped extensions enabled, `extension_dir` set), **`EXTENSIONS.md`** (verified report). The same table goes into the job summary and the release notes
- New workflow inputs: `extension_profile` (`full` | `minimal` = the exact previous configure line), `publish_release`, `build_imagick` (dispatches `build-imagick` against the new release)
- Fixed: the *PHP source commit* field of the release notes was always empty (the old `grep '"sha":"…"'` could not match the API's pretty-printed JSON); the commit now comes from build metadata
- All variant-skip logic moved into one gate step (job-level `if` cannot see the matrix)
- A build test of this workflow (x64, `publish_release=false`) passed all steps including the smoke test before merging
- README rewritten end to end (it still described the 2026-10 state): inputs, extension table generated from `extensions.json`, verification pipeline, repository layout
- First published build (`php-8.7.0-dev-2026-12-11`): the smoke test on the real Windows `php.exe` reported 40 OK / 0 FAIL — sodium, gd (PNG/JPEG/GIF/WebP/BMP/AVIF), curl, intl, mbstring, pgsql, ldap, gmp, tidy, odbc, ffi, snmp, … all load and work. Only `pdo_firebird` is not usable: its DLL builds but needs `fbclient.dll` at run time. Such optional extensions are now reported as *DLL shipped but cannot load* and are left **commented out** in `php.ini-full`, so a fresh `php.ini-full` never prints load warnings
- Note: dependency DLLs of the newly shared extensions (libsodium, libpq, …) must be replaced together with `ext\` when updating an existing XAMPP PHP — see the install steps above

### 2026-11-21 — official php.net build is resolved automatically (PR #1)

- `build-imagick` / `build-mysql`: `qa_version` default `8.6.0RC3` → `auto`. New `.github/scripts/php-official.ps1` picks the newest *complete* official build of `qa_series` (default `8.6`) from QA and `/releases` (GA beats RC), so deleted RC packages no longer 404 and PHP 8.6.0 GA (2026-11-19) and later are used automatically; an exact version can still be pinned
- TS builds for PHP 8.7 inject `/std:c17` (Zend headers require C11; error C1189)
- Nightly 8.7.0-dev builds of 2026-10-23, 2026-11-21 and 2026-12-07

### 2026-10-09 — MySQL (legacy ext/mysql) extension + php.net QA 8.6.0RC3

- PHP 8.7 removed the mysqlnd reverse API (php/php-src PR #21409, commit `58b4cc2df0`, 2026-09-30). Every `php_mysql.dll` compiled against PHP ≤ 8.6 imports `mysqlnd_reverse_api_register_api` from `php8ts.dll` and kills Apache at startup on 8.7 with "Entry Point Not Found" (observed live on XAMPP-Lite 8.7.0). New **`build-mysql.yaml`** + vendored patched source (**`vendor/mysql-patched.zip`**) fix this exactly the way Imagick was fixed for 8.6. The patch covers FOUR upstream API removals: the 8.7 mysqlnd reverse-API removal (registration version-guarded with `#if PHP_VERSION_ID < 80700`), plus `zval_dtor()` → `zval_ptr_dtor()`, `zend_exception_get_default()` → `zend_ce_exception` and the `zend_string*` return of `php_get_current_user()` — the latter three removed/changed in the PHP-8.6 branch as well, so unpatched pecl-database-mysql master compiles against current neither 8.6 nor 8.7. Verified locally against a fresh php-src master (8.7.0-dev) build before pushing; TS builds against own releases, NTS against the official php.net QA build, with fail-fast patch verification and — for PHP ≥ 8.7 targets — a `dumpbin` check that the DLL imports no `mysqlnd_reverse_api_*` symbol. No AVX2 variants: the DLL is pure C and ABI-identical across the AVX2/standard PHP builds of a series (php.net ships PECL DLLs per TS/NTS only).
- `build-imagick.yaml` default `qa_version` bumped `8.6.0RC2` → `8.6.0RC3` — php.net deleted the RC2 QA packages, so the old default would 404 on a fresh run.
- README: documented the MySQL extension; fixed the broken php-apt-builder link.

### 2026-09-26 — universal builds (PHP 8.7.0-dev era) + repository renamed to `php-windows-builds`

- `php/php-src` master bumped to **8.7.0-dev** after the `PHP-8.6` release branch was cut, which made the old repository name (`php86-windows-builds`) and the version-coupled workflow inaccurate. The repository is renamed to **`php-windows-builds`**; all old URLs redirect automatically.
- `build-php-dev-latest.yaml` (renamed from `build-php86-dev-latest.yaml`) is fully version-agnostic:
  - new `php_ref` input — build **any** php/php-src ref: `master`, a release branch, a tag, or a SHA
  - new `php_version=auto` default — the version label is **auto-detected from `main/php_version.h`** of the checked-out source; the release job consumes build metadata via a `build-meta` artifact, so tag/title/asset table are all derived from what was actually built
  - validated by the first universal run: release **`php-8.7.0-dev-2026-09-26`** — correctly labeled 8.7.0-dev (the same-day `php-8.6.0-dev-2026-09-26` snapshot was 8.7.0-dev content under an 8.6 name and was removed in its favor)
- `build-imagick.yaml` — per-variant, honest versioning:
  - the `php_version` naming-only input was **removed**; the new `php_release` input (`latest` / a series like `8.6` / an exact tag) selects which own-repo release the TS variant builds against, and TS artifact names are derived from the release actually used
  - NTS artifact names derive from `qa_version` (default moved to the current php.net QA cycle: **`8.6.0RC2`**, previously `8.6.0beta2`)
  - the TS job now overlays the own devel pack's **`include/`** on the official QA base (in addition to `lib/`), because PHP checks `ZEND_MODULE_API_NO` at extension load (8.6 = `20260924`, 8.7.0-dev = `20260925`) — a DLL compiled against another series' headers would fail to load
  - the release tag/name/asset table/version line are generated from the assets that were actually built; mixed TS/NTS series produce an explicit multi-version release
  - own-releases API URL updated to the new repo name; vendored source renamed to `vendor/imagick-patched.zip`; job names and banners made version-agnostic
- README rewritten to be fully version-agnostic (version specifics now live only in this changelog); stale `php86-apt-builder` link fixed → [`php-apt-builder`](https://github.com/markusfoo/php-apt-builder)

### INIT 8.6 (2026-08 — 2026-09): repository history under the previous name (`php86-windows-builds`)

The repository was created to track the **PHP 8.6.0-dev** master snapshots:

- TS (ZTS) VS18 Windows builds on `windows-2025` runners — x64 + x86, each also as an AVX2 variant (`--enable-native-intrinsics=avx2`), XAMPP-ready (`php8ts.dll` + `php8apache2_4.dll`), with a devel pack (headers + `.lib` + `phpize.bat`) for building PECL extensions
- Releases: `v1.0.0-php8.6.0beta1`, `php-8.6.0-dev-2026-08-19`, `php-8.6.0-dev-2026-08-27`, plus `imagick-php8.6-vs18-x64-*` extension releases. A `php-8.6.0-dev-2026-09-26` snapshot was also published, but master had already moved to 8.7.0-dev by then — that mislabel is what triggered the universalization above (the release was later removed)
- Patched Imagick for the PHP 8.6 API change (`zend_is_callable` no longer exported → `zend_is_callable_ex`), with a hard fail-fast check that the patch is present in the vendored source before building
- Imagick build matrix extended to TS + NTS × ± AVX2, with the ImageMagick headers/libs layout fixed to match `config.w32` expectations and the official QA devel pack used as the `script/` source
