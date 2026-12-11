<?php
/**
 * Runtime smoke test for a built PHP distribution.
 *
 * Reads .github/php-build/extensions.json and, for every extension of the
 * chosen profile, checks that it is loaded AND does real work (sodium really
 * encrypts, gd really encodes PNG/JPEG, zip really round-trips, ...).
 *
 *   php smoke-extensions.php --config=extensions.json [--profile=full]
 *                            [--report=report.md] [--label="PHP 8.7.0-dev x64"]
 *
 * Exit code 1 when a REQUIRED extension is missing/broken or a core module is
 * absent. Optional extensions are reported as OK / not built / WARN and never
 * fail the run.
 */

$opts = getopt('', ['config:', 'profile::', 'report::', 'label::', 'unloadable::']);
$unloadablePath = $opts['unloadable'] ?? null;
$configPath = $opts['config'] ?? null;
$profile    = $opts['profile'] ?? 'full';
$reportPath = $opts['report'] ?? null;
$label      = $opts['label'] ?? ('PHP ' . PHP_VERSION);

if (!$configPath || !is_file($configPath)) {
    fwrite(STDERR, "usage: php smoke-extensions.php --config=extensions.json [--profile=full] [--report=file.md] [--label=text]\n");
    exit(2);
}
$cfg = json_decode(file_get_contents($configPath), true);
if (!isset($cfg['profiles'][$profile])) {
    fwrite(STDERR, "unknown profile '$profile' (available: " . implode(', ', array_keys($cfg['profiles'])) . ")\n");
    exit(2);
}
$extensions = $cfg['profiles'][$profile]['extensions'];
$coreRequired = $cfg['core_required'] ?? [];

/* ------------------------------------------------------------------ probes
 * Each probe returns a short detail string, or throws on failure.
 * A probe may return null to mean "ok, nothing to say".                  */
function need(bool $cond, string $msg): void { if (!$cond) { throw new RuntimeException($msg); } }

function png(int $w = 16, int $h = 16) {
    $im = imagecreatetruecolor($w, $h);
    imagefilledrectangle($im, 0, 0, $w - 1, $h - 1, imagecolorallocate($im, 200, 40, 40));
    return $im;
}
function encoded(callable $fn): string { ob_start(); $fn(); return (string)ob_get_clean(); }

$probes = [
    'bcmath'   => fn() => need(bcadd('1', '2') === '3' && bcpow('2', '70') === '1180591620717411303424', 'bcmath arithmetic'),
    'calendar' => fn() => need(cal_days_in_month(CAL_GREGORIAN, 2, 2024) === 29, 'cal_days_in_month'),
    'ctype'    => fn() => need(ctype_digit('12345') && !ctype_digit('12a'), 'ctype_digit'),
    'pdo'      => fn() => 'drivers: ' . implode(',', PDO::getAvailableDrivers()),
    'libxml'   => fn() => 'libxml ' . LIBXML_DOTTED_VERSION,
    'zlib'     => function () {
        need(gzuncompress(gzcompress('hello zlib')) === 'hello zlib', 'gzcompress round trip');
        return 'zlib ' . ZLIB_VERSION;
    },
    'iconv'    => function () {
        need(strlen(iconv('UTF-8', 'ISO-8859-1', "\xC3\xA9")) === 1, 'iconv UTF-8 -> ISO-8859-1');
    },
    'mbstring' => function () {
        need(mb_strlen("\xD0\xBF\xD1\x80\xD0\xB8\xD0\xB2\xD1\x96\xD1\x82") === 6, 'mb_strlen UTF-8');
        need(function_exists('mb_ereg'), 'mbregex (mb_ereg) missing');
        return 'mbregex ' . (defined('MB_ONIGURUMA_VERSION') ? MB_ONIGURUMA_VERSION : '?');
    },
    'curl'     => function () {
        $v = curl_version();
        need(in_array('https', $v['protocols'], true), 'libcurl without https');
        return 'libcurl ' . $v['version'] . ' / ' . ($v['ssl_version'] ?? 'no ssl');
    },
    'openssl'  => function () {
        $key = random_bytes(32); $iv = random_bytes(12); $tag = '';
        $c = openssl_encrypt('secret', 'aes-256-gcm', $key, OPENSSL_RAW_DATA, $iv, $tag);
        need(openssl_decrypt($c, 'aes-256-gcm', $key, OPENSSL_RAW_DATA, $iv, $tag) === 'secret', 'aes-256-gcm round trip');
        return OPENSSL_VERSION_TEXT;
    },
    'sodium'   => function () {
        $key = sodium_crypto_secretbox_keygen(); $nonce = random_bytes(SODIUM_CRYPTO_SECRETBOX_NONCEBYTES);
        $box = sodium_crypto_secretbox('sodium works', $nonce, $key);
        need(sodium_crypto_secretbox_open($box, $nonce, $key) === 'sodium works', 'secretbox round trip');
        $kp = sodium_crypto_sign_keypair();
        $sig = sodium_crypto_sign_detached('msg', sodium_crypto_sign_secretkey($kp));
        need(sodium_crypto_sign_verify_detached($sig, 'msg', sodium_crypto_sign_publickey($kp)), 'ed25519 sign/verify');
        $h = sodium_crypto_pwhash_str('pw', SODIUM_CRYPTO_PWHASH_OPSLIMIT_INTERACTIVE, SODIUM_CRYPTO_PWHASH_MEMLIMIT_INTERACTIVE);
        need(sodium_crypto_pwhash_str_verify($h, 'pw'), 'argon2 pwhash');
        return 'libsodium ' . SODIUM_LIBRARY_VERSION . ' (secretbox, ed25519, argon2)';
    },
    'gd'       => function () {
        $info = gd_info();
        $im = png();
        $enc = [];
        $hard = ['PNG' => 'imagepng', 'JPEG' => 'imagejpeg', 'GIF' => 'imagegif'];
        $soft = ['WebP' => 'imagewebp', 'BMP' => 'imagebmp', 'AVIF' => 'imageavif', 'JXL' => 'imagejxl', 'HEIF' => 'imageheif'];
        foreach ($hard as $name => $fn) {
            need(function_exists($fn), "$name encoder missing");
            need(strlen(encoded(fn() => $fn($im))) > 20, "$name encode produced no data");
            $enc[] = $name;
        }
        foreach ($soft as $name => $fn) {
            if (function_exists($fn)) {
                try { if (strlen(encoded(fn() => $fn($im))) > 20) { $enc[] = $name; } } catch (Throwable $e) { /* reported by absence */ }
            }
        }
        need(!empty($info['FreeType Support']), 'FreeType missing (imagettftext)');
        $ver = $info['GD Version'] ?? '?';
        return "GD $ver - encodes: " . implode(', ', $enc) . '; FreeType';
    },
    'intl'     => function () {
        $f = new NumberFormatter('en_US', NumberFormatter::DECIMAL);
        need($f->format(1234.5) === '1,234.5', 'NumberFormatter');
        need(class_exists('Collator') && class_exists('Transliterator'), 'Collator/Transliterator');
        return 'ICU ' . INTL_ICU_VERSION;
    },
    'zip'      => function () {
        $f = tempnam(sys_get_temp_dir(), 'zip');
        $z = new ZipArchive();
        need($z->open($f, ZipArchive::OVERWRITE | ZipArchive::CREATE) === true, 'ZipArchive::open');
        $z->addFromString('a.txt', 'zip works'); $z->close();
        $z = new ZipArchive(); $z->open($f);
        $ok = $z->getFromName('a.txt') === 'zip works'; $z->close(); @unlink($f);
        need($ok, 'zip round trip');
    },
    'fileinfo' => function () {
        $png = base64_decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');
        $mime = (new finfo(FILEINFO_MIME_TYPE))->buffer($png);
        need($mime === 'image/png', "finfo returned '$mime'");
        return "finfo -> $mime";
    },
    'exif'     => fn() => need(function_exists('exif_read_data') && function_exists('exif_imagetype'), 'exif functions'),
    'ftp'      => fn() => need(function_exists('ftp_connect'), 'ftp_connect'),
    'gettext'  => fn() => need(function_exists('gettext') && _('x') === 'x', 'gettext'),
    'mysqli'   => fn() => 'client ' . mysqli_get_client_info(),
    'pdo_mysql' => fn() => need(in_array('mysql', PDO::getAvailableDrivers(), true), 'PDO mysql driver not registered') ?: 'driver registered',
    'pdo_sqlite' => function () {
        $p = new PDO('sqlite::memory:');
        $v = $p->query('select sqlite_version()')->fetchColumn();
        return "SQLite $v";
    },
    'sqlite3'  => function () {
        $d = new SQLite3(':memory:');
        $d->exec('create table t(a); insert into t values (42)');
        need($d->querySingle('select a from t') === 42, 'sqlite3 query');
        return 'SQLite ' . SQLite3::version()['versionString'];
    },
    'soap'     => function () { new SoapServer(null, ['uri' => 'urn:smoke']); },
    'sockets'  => function () {
        $s = socket_create(AF_INET, SOCK_STREAM, SOL_TCP);
        need($s !== false, 'socket_create');
        socket_close($s);
    },
    'shmop'    => function () {
        $key = 0x7a1b2c3d + random_int(0, 0xffff);
        $id = shmop_open($key, 'c', 0644, 16);
        need($id !== false, 'shmop_open');
        shmop_write($id, 'shm', 0);
        $ok = shmop_read($id, 0, 3) === 'shm';
        shmop_delete($id);
        need($ok, 'shmop round trip');
    },
    'xsl'      => function () {
        $xsl = new DOMDocument(); $xsl->loadXML('<xsl:stylesheet version="1.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform"><xsl:output method="text"/><xsl:template match="/"><xsl:value-of select="1+1"/></xsl:template></xsl:stylesheet>');
        $p = new XSLTProcessor(); $p->importStylesheet($xsl);
        $doc = new DOMDocument(); $doc->loadXML('<a/>');
        need(trim($p->transformToXml($doc)) === '2', 'XSLT transform');
        return 'libxslt ' . (defined('LIBXSLT_DOTTED_VERSION') ? LIBXSLT_DOTTED_VERSION : '?');
    },
    'bz2'      => fn() => need(bzdecompress(bzcompress('bz2 works')) === 'bz2 works', 'bzip2 round trip'),
    'com_dotnet' => function () {
        if (PHP_OS_FAMILY !== 'Windows') { return 'SKIP'; }
        need(class_exists('COM'), 'COM class');
    },
    'gmp'      => function () {
        need(gmp_strval(gmp_pow(2, 100)) === '1267650600228229401496703205376', 'gmp_pow');
        return 'GMP ' . GMP_VERSION;
    },
    'ldap'     => fn() => need(function_exists('ldap_connect'), 'ldap_connect'),
    'pgsql'    => fn() => need(function_exists('pg_connect'), 'pg_connect'),
    'pdo_pgsql' => fn() => need(in_array('pgsql', PDO::getAvailableDrivers(), true), 'PDO pgsql driver') ?: 'driver registered',
    'odbc'     => fn() => need(function_exists('odbc_connect'), 'odbc_connect'),
    'pdo_odbc' => fn() => need(in_array('odbc', PDO::getAvailableDrivers(), true), 'PDO odbc driver') ?: 'driver registered',
    'tidy'     => function () {
        $t = tidy_parse_string('<p>x', ['show-body-only' => true], 'utf8'); $t->cleanRepair();
        need(str_contains((string)$t, '<p>x</p>'), 'tidy repair');
        return 'tidy ' . tidy_get_release();
    },
    'enchant'  => fn() => need(function_exists('enchant_broker_init'), 'enchant_broker_init'),
    'ffi'      => function () { need(FFI::new('int') !== null, 'FFI::new'); },
    'dba'      => fn() => 'handlers: ' . implode(',', dba_handlers()),
    'snmp'     => fn() => need(function_exists('snmpget'), 'snmpget'),
    'pdo_firebird' => fn() => need(in_array('firebird', PDO::getAvailableDrivers(), true), 'PDO firebird driver') ?: 'driver registered',
    'sysvshm'  => fn() => need(function_exists('shm_attach'), 'shm_attach'),
];

/* ------------------------------------------------------------------- run */
$rows = [];       // [name, mode, required, status, detail]
$failed = [];
$unloadable = [];
$loaded = array_map('strtolower', get_loaded_extensions());

foreach ($extensions as $e) {
    $name = $e['name']; $mode = $e['mode']; $req = !empty($e['required']);
    if ($name === 'com_dotnet' && PHP_OS_FAMILY !== 'Windows') {
        $rows[] = [$name, $mode, $req, 'SKIP', 'Windows-only extension']; continue;
    }
    if (!in_array(strtolower($name), $loaded, true)) {
        if ($req) { $rows[] = [$name, $mode, $req, 'FAIL', 'NOT LOADED']; $failed[] = $name; }
        else {
            $dll = rtrim((string)ini_get('extension_dir'), '/\\') . DIRECTORY_SEPARATOR . 'php_' . $name . '.dll';
            if (is_file($dll)) {
                $rows[] = [$name, $mode, $req, '--', 'DLL shipped but cannot load (runtime dependency missing, e.g. a client library) - left disabled in php.ini-full'];
                $unloadable[] = $name;
            } else {
                $rows[] = [$name, $mode, $req, '--', 'not built (dependency missing at build time)'];
            }
        }
        continue;
    }
    try {
        $detail = isset($probes[$name]) ? $probes[$name]() : null;
        $detail = is_string($detail) ? $detail : 'ok';
        if ($detail === 'SKIP') { $rows[] = [$name, $mode, $req, 'SKIP', 'not testable on ' . PHP_OS_FAMILY]; continue; }
        $rows[] = [$name, $mode, $req, 'OK', $detail];
    } catch (Throwable $t) {
        if ($req) { $rows[] = [$name, $mode, $req, 'FAIL', get_class($t) . ': ' . $t->getMessage()]; $failed[] = $name; }
        else      { $rows[] = [$name, $mode, $req, 'WARN', get_class($t) . ': ' . $t->getMessage()]; }
    }
}

$coreMissing = [];
foreach ($coreRequired as $c) { if (!in_array(strtolower($c), $loaded, true)) { $coreMissing[] = $c; } }

/* ---------------------------------------------------------------- output */
echo "== $label ==\n";
echo 'PHP ' . PHP_VERSION . ' ' . (PHP_ZTS ? 'ZTS' : 'NTS') . ' ' . (PHP_INT_SIZE * 8) . "-bit " . PHP_OS_FAMILY . "\n\n";
foreach ($rows as [$n, $m, $r, $s, $d]) {
    printf("[%-4s] %-13s %-6s %s%s\n", $s, $n, $m, $d, ($r ? '' : '  (optional)'));
}
$coreTotal = count($coreRequired);
echo "\ncore modules: " . ($coreTotal - count($coreMissing)) . "/$coreTotal present" . ($coreMissing ? ' - MISSING: ' . implode(', ', $coreMissing) : '') . "\n";

$count = fn(string $s) => count(array_filter($rows, fn($r) => $r[3] === $s));
$summary = sprintf('%d OK, %d FAIL, %d WARN, %d not built, %d skipped', $count('OK'), $count('FAIL'), $count('WARN'), $count('--'), $count('SKIP'));
echo "summary: $summary\n";

if ($reportPath) {
    $md  = "### Extensions - $label\n\n";
    $md .= "PHP " . PHP_VERSION . ' ' . (PHP_ZTS ? 'ZTS' : 'NTS') . ' ' . (PHP_INT_SIZE * 8) . "-bit - $summary\n\n";
    $md .= "| Extension | Type | Status | Details |\n|---|---|---|---|\n";
    $icon = ['OK' => 'OK', 'FAIL' => '**FAIL**', 'WARN' => 'warn', '--' => 'not built', 'SKIP' => 'skipped'];
    foreach ($rows as [$n, $m, $r, $s, $d]) {
        $md .= sprintf("| `%s`%s | %s | %s | %s |\n", $n, $r ? '' : ' *(optional)*', $m, $icon[$s], str_replace('|', '/', $d));
    }
    $md .= "\nCore: " . ($coreTotal - count($coreMissing)) . "/$coreTotal modules present" . ($coreMissing ? ' - **missing: ' . implode(', ', $coreMissing) . '**' : '') . "\n";
    file_put_contents($reportPath, $md);
}

if ($unloadablePath) { file_put_contents($unloadablePath, implode("\n", $unloadable)); }

if ($failed || $coreMissing) {
    fwrite(STDERR, "\nSMOKE TEST FAILED: " . implode(', ', array_merge($failed, $coreMissing)) . "\n");
    exit(1);
}
exit(0);
