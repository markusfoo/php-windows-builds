# PHP @@VERSION@@ - Thread Safe Windows Build (VS2024)

| Field | Value |
|---|---|
| **Build date** | @@DATE@@ @@TIME@@ |
| **Source ref** | `@@REF@@` |
| **PHP source commit** | [@@COMMIT@@](https://github.com/php/php-src/commit/@@COMMIT_FULL@@) |
| **Compiler** | Visual Studio 2024 (VC18, vs18) |
| **Build type** | Thread Safe (ZTS) - for Apache mod_php and XAMPP |
| **Architectures** | x86, x64 + AVX2 variants |
| **Extension set** | `@@PROFILE@@` (verified by a runtime smoke test, see the table below) |

## Downloads

Each zip is a **complete PHP distribution** - ready to extract and use.

| Asset | Architecture | Optimization |
|---|---|---|
| `php-@@VERSION@@-ts-Win32-vs18-x64.zip` | x64 | Standard |
| `php-@@VERSION@@-ts-Win32-vs18-x86.zip` | x86 | Standard |
| `php-@@VERSION@@-ts-Win32-vs18-x64-AVX2.zip` | x64 | AVX2 |
| `php-@@VERSION@@-ts-Win32-vs18-x86-AVX2.zip` | x86 | AVX2 |
| `php-devel-pack-@@VERSION@@-ts-Win32-vs18-x64.zip` | x64 | Devel pack (headers + libs + phpize) |

## Contents

- `php.exe`, `php-cgi.exe`, `phpdbg.exe` (CLI, FastCGI, debugger)
- `php8ts.dll` (TS engine for Apache mod_php), `php8apache2_4.dll` (Apache 2.4 module)
- `ext/*.dll` - extension DLLs (gd, sodium, intl, curl, mbstring, mysqli, pdo_*, zip, soap, xsl, ...)
- `php.ini-full` - **every extension in `ext\` already enabled** (copy it to `php.ini`), plus `php.ini-development` / `php.ini-production`
- `EXTENSIONS.md` - the verified extension report of this exact build
- `php_imagick.dll` + ImageMagick DLLs - added to the **x64 / x64-AVX2** zips by the chained `build-imagick` run (built against this exact release and load-tested with its `php.exe`)
- Dependency DLLs (libsodium, libcrypto, libssl, icu, libpq, ...) next to `php.exe`
- **Devel pack** (x64): headers, `.lib` files, `phpize.bat` - for building PECL extensions

## Installation (XAMPP)

1. Download `x64-AVX2.zip` for best performance on modern CPUs
2. Stop Apache
3. Replace `php8ts.dll`, `php8apache2_4.dll`, `php.exe`, `ext\` **and the dependency DLLs** in `C:\xampp\php\`
4. Use `php.ini-full` as a starting `php.ini` (or enable only the extensions you need)
5. Start Apache
6. Verify: `C:\xampp\php\php.exe -v` and `php -m`

## Source

- Built from: https://github.com/php/php-src (ref: `@@REF@@`)
- Commit: @@COMMIT_FULL@@
- PHP SDK: https://github.com/php/php-sdk-binary-tools
- Compiler: VS2024 (vs18) on a windows-2025 runner; AVX2 via `--enable-native-intrinsics=avx2`
- Extension set definition: [`.github/php-build/extensions.json`](https://github.com/markusfoo/php-windows-builds/blob/main/.github/php-build/extensions.json)

---

*Automated build via workflow `build-php-dev-latest.yaml`.*

