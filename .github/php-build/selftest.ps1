# Self-tests for .github/scripts/php-build.ps1. Pure PowerShell, runs on any OS.
# Executed first in CI so a broken helper fails in seconds, not after a
# multi-hour compile.  Usage: pwsh -File .github/php-build/selftest.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here '..\scripts\php-build.ps1')
$cfg = Join-Path $here 'extensions.json'
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("pwb-selftest-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $tmp | Out-Null

$script:fail = 0
function Check([string]$Name, [bool]$Ok) {
    if ($Ok) { Write-Host "PASS  $Name" } else { Write-Host "FAIL  $Name"; $script:fail++ }
}
function Throws([scriptblock]$Block) {
    try { & $Block | Out-Null; return $null } catch { return $_.Exception.Message }
}

# ---- synthetic configure output (same table layout as confutils.js) --------
function New-ConfigureLog([string]$Path, [string[]]$Without = @(), [string[]]$Warnings = @()) {
    $c = Get-ExtensionConfig $cfg
    $rows = @()
    foreach ($e in $c.profiles.full.extensions) { if ($Without -notcontains $e.name) { $rows += ,@($e.name, $e.mode) } }
    foreach ($n in 'date', 'hash', 'json', 'pcre', 'reflection', 'spl', 'standard', 'random', 'session', 'filter', 'dom', 'simplexml', 'xml', 'mysqlnd', 'phar') { $rows += ,@($n, 'static') }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('Some unrelated configure noise')
    foreach ($w in $Warnings) { [void]$sb.AppendLine("WARNING: $w"); [void]$sb.AppendLine('') }
    [void]$sb.AppendLine('Enabled extensions:'); [void]$sb.AppendLine('-----------------')
    [void]$sb.AppendLine('| Extension | Mode   |'); [void]$sb.AppendLine('-----------------')
    foreach ($r in ($rows | Sort-Object { $_[0] })) { [void]$sb.AppendLine(("| {0,-12} | {1} |" -f $r[0], $r[1])) }
    [void]$sb.AppendLine('-----------------'); [void]$sb.AppendLine(''); [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Enabled Zend extensions:'); [void]$sb.AppendLine('-----------------')
    [void]$sb.AppendLine('| Extension | Mode   |'); [void]$sb.AppendLine('-----------------')
    [void]$sb.AppendLine('| opcache   | static |'); [void]$sb.AppendLine('-----------------'); [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Enabled SAPI:'); [void]$sb.AppendLine('| Sapi Name |'); [void]$sb.AppendLine('| cli |'); [void]$sb.AppendLine('| cgi |')
    [void]$sb.AppendLine('| Build type | Release |'); [void]$sb.AppendLine('| Thread Safety | Yes |')
    [System.IO.File]::WriteAllText($Path, $sb.ToString())
}

# ---- Get-ConfigureArgs ----------------------------------------------------
$a = Get-ConfigureArgs -ConfigPath $cfg -Profile full -ExtraArgs '--enable-native-intrinsics=avx2'
Check 'full: starts with --enable-zts'            ($a.StartsWith('--enable-zts'))
Check 'full: ends with the extra (AVX2) option'   ($a.EndsWith('--enable-native-intrinsics=avx2'))
Check 'full: sodium requested as shared'          ($a -match '(^| )--with-sodium=shared( |$)')
Check 'full: gd requested as shared'              ($a -match '(^| )--with-gd=shared( |$)')
Check 'full: no duplicate options'                (@(($a -split ' ') | Group-Object | Where-Object Count -gt 1).Count -eq 0)
$x = Get-ConfigureArgs -ConfigPath $cfg -Profile full -Exclude @('gmp')
Check 'exclude drops the optional extension'      (($x -notmatch '--with-gmp') -and ($x -match '--with-sodium'))
Check 'exclude of a REQUIRED extension throws'    ((Throws { Get-ConfigureArgs -ConfigPath $cfg -Profile full -Exclude @('sodium') }) -match 'REQUIRED')
$m = Get-ConfigureArgs -ConfigPath $cfg -Profile minimal
Check 'minimal: the legacy 29-option line'        ((($m -split ' ').Count -eq 29) -and $m.StartsWith('--enable-zts --enable-cli') -and $m.EndsWith('--enable-xsl'))
Check 'unknown profile throws a clear message'    ((Throws { Get-ConfigureArgs -ConfigPath $cfg -Profile nope }) -match "Unknown extension profile 'nope' \(available: full, minimal\)")

# ---- Test-ConfiguredExtensions --------------------------------------------
$ok = Join-Path $tmp 'ok.log'
New-ConfigureLog $ok -Without @('gmp', 'ffi', 'snmp') -Warnings @('libgmp not enabled; libraries and headers not found')
$r = Test-ConfiguredExtensions -ConfigPath $cfg -LogPath $ok -Profile full 6>$null
Check 'complete configure passes'                 ($r.Configured.Count -gt 40)
Check 'configure warning is captured'             (@($r.Warnings).Count -eq 1)
Check 'zend extension table is merged'            ($r.Configured['opcache'] -eq 'static')
Check 'missing OPTIONAL extensions only reported' ((@($r.MissingOptional) | Sort-Object) -join ',' -eq 'ffi,gmp,snmp')

$bad = Join-Path $tmp 'bad.log'
New-ConfigureLog $bad -Without @('sodium') -Warnings @('libsodium not enabled; libraries and headers not found')
$msg = Throws { Test-ConfiguredExtensions -ConfigPath $cfg -LogPath $bad -Profile full 6>$null }
Check 'silently dropped REQUIRED sodium FAILS'    ($msg -match 'REQUIRED' -and $msg -match 'sodium' -and $msg -match 'libsodium not enabled')

$empty = Join-Path $tmp 'empty.log'; Set-Content $empty 'configure aborted early'
Check 'log without a table FAILS'                 ((Throws { Test-ConfiguredExtensions -ConfigPath $cfg -LogPath $empty -Profile full 6>$null }) -match "Enabled extensions")

$ex = Test-ConfiguredExtensions -ConfigPath $cfg -LogPath $ok -Profile full -Exclude @('gmp') 6>$null
Check 'excluded extension is not reported missing' (@($ex.MissingOptional) -notcontains 'gmp')

# ---- Get-FailedOptionalExtensions -----------------------------------------
$b1 = Join-Path $tmp 'b1.log'
@'
   Creating library x64\Release_TS\php_gd.lib
C:\a\php-src\ext\gmp\gmp.c(120): error C2065: 'mpz_foo': undeclared identifier
x64\Release_TS\php_ldap.dll : fatal error LNK1120: 3 unresolved externals
NMAKE : fatal error U1077: 'cl.exe' : return code '0x2'
Stop.
'@ | Set-Content $b1
$f = Get-FailedOptionalExtensions -ConfigPath $cfg -LogPath $b1 -Profile full
Check 'optional compile/link failures attributed'  ((@($f.Optional) | Sort-Object) -join ',' -eq 'gmp,ldap' -and @($f.Other).Count -eq 0)

$b2 = Join-Path $tmp 'b2.log'
@'
C:\a\php-src\ext\sodium\libsodium.c(10): error C2143: syntax error: missing ';'
C:\a\php-src\ext\gmp\gmp.c(120): error C2065: 'mpz_foo': undeclared identifier
NMAKE : fatal error U1077: 'cl.exe' : return code '0x2'
'@ | Set-Content $b2
$f = Get-FailedOptionalExtensions -ConfigPath $cfg -LogPath $b2 -Profile full
Check 'error in a REQUIRED extension is NOT forgiven' (@($f.Other).Count -eq 1 -and $f.Other[0] -match 'sodium')

$b3 = Join-Path $tmp 'b3.log'
'C:\a\php-src\Zend\zend_vm_execute.h(5): error C2065: foo: undeclared identifier' | Set-Content $b3
$f = Get-FailedOptionalExtensions -ConfigPath $cfg -LogPath $b3 -Profile full
Check 'core error is NOT forgiven'                 (@($f.Other).Count -eq 1 -and @($f.Optional).Count -eq 0)

# ---- New-FullIni ----------------------------------------------------------
$d = Join-Path $tmp 'dist'; New-Item -ItemType Directory -Force (Join-Path $d 'ext') | Out-Null
foreach ($n in 'gd', 'mbstring', 'sodium', 'zend_test', 'curl', 'opcache', 'snmp') { New-Item -ItemType File -Force (Join-Path $d "ext\php_$n.dll") | Out-Null }
Set-Content (Join-Path $d 'php.ini-development') "[PHP]`n;extension_dir = `"ext`"`nmemory_limit=128M`n"
$o = New-FullIni -DistDir $d 6>$null
$txt = Get-Content (Join-Path $d 'php.ini-full') -Raw
Check 'ini: mbstring first, test modules skipped'  ((@($o) -join ',') -eq 'mbstring,curl,gd,sodium,opcache')
Check 'ini: extension_dir uncommented'             ($txt -match '(?m)^extension_dir = "ext"')
Check 'ini: loads sodium'                          ($txt -match '(?m)^extension=sodium\r?$')
Check 'ini: opcache is a zend_extension'           ($txt -match '(?m)^zend_extension=opcache\r?$' -and $txt -notmatch '(?m)^extension=opcache')
Check 'ini: snmp shipped but commented out'        ($txt -match '(?m)^;extension=snmp' -and $txt -notmatch '(?m)^extension=snmp')
Check 'ini: original settings kept'                ($txt -match 'memory_limit=128M')

Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
Write-Host ''
if ($script:fail) { Write-Host "$($script:fail) FAILED"; exit 1 } else { Write-Host 'ALL PASSED' }
