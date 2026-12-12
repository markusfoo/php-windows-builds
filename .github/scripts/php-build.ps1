# ============================================================================
# php-build.ps1 -- helpers for the extension-aware PHP Windows build.
# Dot-source it:  . .github\scripts\php-build.ps1
#
# Why this exists: on Windows, configure.js does NOT fail when an extension's
# dependency is missing -- it prints "WARNING: ... not enabled; libraries and
# headers not found" and silently drops the extension. A build can therefore
# "succeed" and ship without sodium/gd/... These helpers make that loud.
# ============================================================================

function Get-ExtensionConfig {
    param([Parameter(Mandatory)][string]$ConfigPath)
    if (-not (Test-Path -LiteralPath $ConfigPath)) { throw "Extension config not found: $ConfigPath" }
    Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
}

function Get-ExtensionProfile {
    param([Parameter(Mandatory)]$Config, [Parameter(Mandatory)][string]$Profile)
    $names = @($Config.profiles.PSObject.Properties.Name)
    if ($names -notcontains $Profile) {
        throw "Unknown extension profile '$Profile' (available: $($names -join ', '))"
    }
    $Config.profiles.$Profile
}

# Builds the configure.bat argument string for a profile.
#   -ExtraArgs  extra options appended last (e.g. --enable-native-intrinsics=avx2)
#   -Exclude    OPTIONAL extension names to leave out (used by the compile-retry loop)
function Get-ConfigureArgs {
    param(
        [Parameter(Mandatory)][string]$ConfigPath,
        [string]$Profile = 'full',
        [string]$ExtraArgs = '',
        [string[]]$Exclude = @()
    )
    $cfg = Get-ExtensionConfig $ConfigPath
    $p = Get-ExtensionProfile $cfg $Profile
    $exc = @($Exclude | Where-Object { $_ })
    $exts = @($p.extensions | Where-Object { $_ })

    foreach ($e in $exc) {
        $hit = @($exts | Where-Object { $_.name -eq $e })
        if ($hit.Count -eq 0) { throw "Cannot exclude '$e': it is not part of profile '$Profile'" }
        if ($hit[0].required) { throw "Cannot exclude REQUIRED extension '$e'" }
    }

    $list = New-Object System.Collections.Generic.List[string]
    foreach ($a in @($p.sapi))       { if ($a) { $list.Add([string]$a) } }
    foreach ($e in $exts)            { if ($exc -notcontains $e.name) { $list.Add([string]$e.arg) } }
    foreach ($a in @($p.extra_args)) { if ($a) { $list.Add([string]$a) } }
    if ($ExtraArgs) { foreach ($a in ($ExtraArgs -split '\s+')) { if ($a) { $list.Add($a) } } }

    $seen = @{}
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($a in $list) { if (-not $seen.ContainsKey($a)) { $seen[$a] = $true; $out.Add($a) } }
    $out -join ' '
}

# Parses the "Enabled extensions" / "Enabled Zend extensions" tables that
# configure.js prints at the end. Returns @{ Found; Extensions; Zend }.
function Read-ConfigureTables {
    param([Parameter(Mandatory)][string]$LogPath)
    $res = @{ Found = $false; Extensions = @{}; Zend = @{} }
    $section = ''
    foreach ($l in (Get-Content -LiteralPath $LogPath)) {
        if     ($l -match '^\s*Enabled extensions:\s*$')      { $section = 'ext';  $res.Found = $true; continue }
        elseif ($l -match '^\s*Enabled Zend extensions:\s*$') { $section = 'zend'; continue }
        elseif ($l -match '^\s*Enabled SAPI:\s*$')            { $section = '';     continue }
        if ($section -and $l -match '^\|\s*([A-Za-z0-9_ ]+?)\s*\|\s*(shared|static)\s*\|\s*$') {
            $n = $Matches[1].ToLowerInvariant(); $m = $Matches[2]
            if ($section -eq 'ext') { $res.Extensions[$n] = $m } else { $res.Zend[$n] = $m }
        }
    }
    $res
}

# Verifies configure's result against the profile. THROWS when a REQUIRED
# extension is not enabled (the silent-skip failure mode). Optional extensions
# that were not enabled are only reported. Returns a summary object.
function Test-ConfiguredExtensions {
    param(
        [Parameter(Mandatory)][string]$ConfigPath,
        [Parameter(Mandatory)][string]$LogPath,
        [string]$Profile = 'full',
        [string[]]$Exclude = @()
    )
    $cfg = Get-ExtensionConfig $ConfigPath
    $p = Get-ExtensionProfile $cfg $Profile
    $t = Read-ConfigureTables -LogPath $LogPath
    if (-not $t.Found) { throw "Could not find the 'Enabled extensions' table in $LogPath - did configure really finish?" }

    $configured = @{}
    foreach ($k in $t.Extensions.Keys) { $configured[$k] = $t.Extensions[$k] }
    foreach ($k in $t.Zend.Keys)       { $configured[$k] = $t.Zend[$k] }

    $warnings = @(Get-Content -LiteralPath $LogPath | Where-Object { $_ -match '^\s*WARNING:' } | ForEach-Object { $_.Trim() })

    $missReq = @(); $missOpt = @(); $modeDiff = @()
    foreach ($e in @($p.extensions | Where-Object { $_ })) {
        if ($Exclude -contains $e.name) { continue }
        $got = $configured[$e.name.ToLowerInvariant()]
        if (-not $got) {
            if ($e.required) { $missReq += "$($e.name) (wanted $($e.mode), got NOT ENABLED)" } else { $missOpt += $e.name }
        } elseif ($got -ne $e.mode) {
            $modeDiff += "$($e.name): wanted $($e.mode), configure chose $got"
        }
    }

    Write-Host ("Configured extensions: {0} ({1} shared)" -f $configured.Count, @($configured.Values | Where-Object { $_ -eq 'shared' }).Count)
    if ($missOpt.Count)   { Write-Host "Optional extensions NOT enabled (dependency missing): $($missOpt -join ', ')" }
    if ($modeDiff.Count)  { Write-Host "Mode differences: $($modeDiff -join '; ')" }
    if ($warnings.Count)  {
        Write-Host 'configure WARNINGs (an extension whose dependency is missing is skipped with one of these):'
        $warnings | ForEach-Object { Write-Host "  $_" }
    }

    if ($missReq.Count) {
        throw ("REQUIRED extension(s) not enabled by configure: {0}. Related configure warnings: {1}" -f ($missReq -join ', '), ($warnings -join ' | '))
    }
    [pscustomobject]@{
        Configured      = $configured
        Warnings        = $warnings
        MissingOptional = $missOpt
        ModeDiff        = $modeDiff
    }
}

# Reads an nmake log and decides whether the failure is confined to OPTIONAL
# extensions. Returns @{ Optional = <names to drop>; Other = <error lines that
# cannot be blamed on an optional extension> }. Errors in the core or in a
# REQUIRED extension land in Other and must fail the build.
function Get-FailedOptionalExtensions {
    param(
        [Parameter(Mandatory)][string]$ConfigPath,
        [Parameter(Mandatory)][string]$LogPath,
        [string]$Profile = 'full'
    )
    $cfg = Get-ExtensionConfig $ConfigPath
    $p = Get-ExtensionProfile $cfg $Profile
    $optional = @($p.extensions | Where-Object { $_ -and -not $_.required } | ForEach-Object { $_.name.ToLowerInvariant() })

    $opt = New-Object System.Collections.Generic.List[string]
    $other = New-Object System.Collections.Generic.List[string]
    foreach ($line in (Get-Content -LiteralPath $LogPath)) {
        if ($line -notmatch '(\berror\s+[A-Z]+\d+|fatal error)') { continue }
        # consequences of a failed command, not causes
        if ($line -match 'NMAKE\s*:\s*fatal error U10(77|73)' -or $line -match '^\s*Stop\.\s*$') { continue }

        $name = $null
        if     ($line -match '[\\/]ext[\\/]([A-Za-z0-9_]+)[\\/]') { $name = $Matches[1] }
        elseif ($line -match '\bphp_([A-Za-z0-9_]+)\.(dll|lib|exp|obj)') { $name = $Matches[1] }

        if ($name -and ($optional -contains $name.ToLowerInvariant())) {
            if (-not $opt.Contains($name.ToLowerInvariant())) { $opt.Add($name.ToLowerInvariant()) }
        } else {
            $other.Add($line.Trim())
        }
    }
    [pscustomobject]@{ Optional = @($opt); Other = @($other) }
}

# Writes php.ini-full: php.ini-development + extension_dir + every built
# extension DLL enabled. Returns the ordered list of enabled names.
# mbstring goes first (exif and others depend on it); the rest alphabetically.
function New-FullIni {
    param(
        [Parameter(Mandatory)][string]$DistDir,
        # shipped, but left commented out: loading them has side effects.
        # snmp: net-snmp creates c:\usr\... and prints MIB warnings on every start.
        [string[]]$DefaultOff = @('snmp')
    )
    $skip = @('zend_test', 'dl_test')          # test-only modules
    $src = Join-Path $DistDir 'php.ini-development'
    if (-not (Test-Path -LiteralPath $src)) { throw "php.ini-development not found in $DistDir" }

    $all = @(Get-ChildItem -LiteralPath (Join-Path $DistDir 'ext') -Filter 'php_*.dll' -ErrorAction SilentlyContinue |
        ForEach-Object { $_.BaseName -replace '^php_', '' } |
        Where-Object { $skip -notcontains $_ } | Sort-Object)
    $off = @($all | Where-Object { $DefaultOff -contains $_ })
    $names = @($all | Where-Object { $DefaultOff -notcontains $_ })
    $zend = @($names | Where-Object { $_ -eq 'opcache' })
    $plain = @($names | Where-Object { $_ -ne 'opcache' })
    $ordered = @()
    if ($plain -contains 'mbstring') { $ordered += 'mbstring' }
    $ordered += @($plain | Where-Object { $_ -ne 'mbstring' })

    $ini = Get-Content -LiteralPath $src -Raw
    $ini = [regex]::Replace($ini, '(?m)^;\s*extension_dir\s*=\s*"ext"\s*$', 'extension_dir = "ext"')

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('; ============================================================================')
    [void]$sb.AppendLine('; php.ini-full -- every extension DLL shipped in ext\ is enabled below.')
    [void]$sb.AppendLine('; Generated by the build; copy to php.ini and remove what you do not need.')
    [void]$sb.AppendLine('; ============================================================================')
    foreach ($z in $zend)    { [void]$sb.AppendLine("zend_extension=$z") }
    foreach ($n in $ordered) { [void]$sb.AppendLine("extension=$n") }
    foreach ($n in $off)     { [void]$sb.AppendLine(";extension=$n   ; shipped but off by default (side effects on load) - uncomment if you need it") }

    $out = Join-Path $DistDir 'php.ini-full'
    [System.IO.File]::WriteAllText($out, $ini.TrimEnd() + "`r`n" + $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "Wrote $out with $($ordered.Count + $zend.Count) extensions: $((@($ordered) + @($zend)) -join ', ')"
    @($ordered) + @($zend)
}
