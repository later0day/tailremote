[CmdletBinding()]
param(
    [ValidateSet('x64')][string]$Architecture = 'x64',
    [string]$InstallDir = $(if ($env:TAILRTC_MBEDTLS_PREFIX) { $env:TAILRTC_MBEDTLS_PREFIX } else { Join-Path (Split-Path $PSScriptRoot -Parent) '.deps\mbedtls-min' }),
    [string]$CacheDir = $(Join-Path (Split-Path $PSScriptRoot -Parent) '.deps\cache'),
    [switch]$ToolchainCacheKeyOnly
)
$ErrorActionPreference = 'Stop'

function Resolve-MsvcToolchain {
    # Ask the same CMake generator used by the build, rather than guessing from
    # PATH, the runner image label, or only the two-digit MSVC toolset number.
    $probeDir = Join-Path ([System.IO.Path]::GetTempPath()) "tailrtc-msvc-$([guid]::NewGuid())"
    $probeSource = Join-Path $probeDir 'src'
    $probeBuild = Join-Path $probeDir 'build'
    try {
        New-Item -ItemType Directory -Force $probeSource | Out-Null
        Set-Content -LiteralPath (Join-Path $probeSource 'CMakeLists.txt') -Value @'
cmake_minimum_required(VERSION 3.24)
project(TailRTCMsvcIdentity C)
if(NOT MSVC OR NOT CMAKE_C_COMPILER_ID STREQUAL "MSVC")
    message(FATAL_ERROR "The Mbed TLS LTCG cache requires the actual MSVC compiler")
endif()
file(WRITE "${CMAKE_BINARY_DIR}/toolchain.txt"
    "compiler=${CMAKE_C_COMPILER}\n"
    "version=${CMAKE_C_COMPILER_VERSION}\n"
    "generator=${CMAKE_GENERATOR}\n"
    "instance=${CMAKE_GENERATOR_INSTANCE}\n"
    "toolset=${CMAKE_VS_PLATFORM_TOOLSET}\n")
'@
        & cmake -S $probeSource -B $probeBuild -A $Architecture | Out-Host
        if ($LASTEXITCODE -ne 0) { throw 'Cannot resolve the actual MSVC toolchain' }
        $metadata = @{}
        foreach ($line in (Get-Content -LiteralPath (Join-Path $probeBuild 'toolchain.txt'))) {
            $parts = $line -split '=', 2
            if ($parts.Count -ne 2 -or [string]::IsNullOrWhiteSpace($parts[1])) {
                throw 'Incomplete MSVC toolchain metadata; refusing a shared cache identity'
            }
            $metadata[$parts[0]] = $parts[1]
        }
        foreach ($field in @('compiler', 'version', 'generator', 'instance', 'toolset')) {
            if ([string]::IsNullOrWhiteSpace($metadata[$field])) { throw "Missing MSVC $field" }
        }
        if ($metadata.version -notmatch '^\d+\.\d+\.\d+(\.\d+)?$' -or
            $metadata.generator -notmatch '^Visual Studio ' -or $metadata.toolset -notmatch '^v\d+$') {
            throw 'Unrecognized MSVC compiler version or generator'
        }
        if ($metadata.compiler -notmatch '[\\/]VC[\\/]Tools[\\/]MSVC[\\/](?<tools>\d+\.\d+\.\d+)[\\/]bin[\\/]Host(?<host>x64|x86)[\\/]x64[\\/]cl\.exe$') {
            throw 'Cannot determine the selected MSVC tools version and host architecture'
        }
        $toolsVersion = $Matches.tools
        $hostArchitecture = $Matches.host
        $fullVersion = (Get-Item -LiteralPath $metadata.compiler).VersionInfo.FileVersion
        if ([string]::IsNullOrWhiteSpace($fullVersion) -or $fullVersion -notmatch '^\d+\.\d+\.\d+\.\d+$') {
            throw 'Missing full cl.exe file version; refusing a shared cache identity'
        }
        $compilerHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $metadata.compiler).Hash.ToLowerInvariant()
        $identity = @($metadata.version, $fullVersion, $metadata.generator, $metadata.instance,
                      $metadata.toolset, $toolsVersion, $hostArchitecture, $Architecture, $compilerHash) -join '|'
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try {
            $digest = [System.BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($identity))).Replace('-', '').ToLowerInvariant()
        } finally { $sha.Dispose() }
        return [pscustomobject]@{
            Generator = $metadata.generator
            Instance = $metadata.instance
            Toolset = "$($metadata.toolset),host=$hostArchitecture,version=$toolsVersion"
            CacheKey = "msvc-$($metadata.version)-$($metadata.toolset)-${toolsVersion}-${digest}"
        }
    } finally {
        if (Test-Path -LiteralPath $probeDir) { Remove-Item -LiteralPath $probeDir -Recurse -Force }
    }
}

$toolchain = Resolve-MsvcToolchain
if ($ToolchainCacheKeyOnly) {
    Write-Output $toolchain.CacheKey
    exit 0
}

$tailrtcDir = Split-Path $PSScriptRoot -Parent
$configFile = Join-Path $tailrtcDir 'third_party\mbedtls_tailrtc_config.h'
$cngAltDir = Join-Path $tailrtcDir 'third_party\cng_alt'
if (!(Test-Path -LiteralPath $configFile)) {
    throw "Missing Mbed TLS config at $configFile"
}
if (!(Test-Path -LiteralPath $cngAltDir)) {
    throw "Missing Windows CNG ALT headers at $cngAltDir"
}

$mbedVersion = '3.6.4'
$tarballName = "mbedtls-$mbedVersion.tar.bz2"
$mbedUrl = "https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-$mbedVersion/$tarballName"
$mbedSha256 = 'ec35b18a6c593cf98c3e30db8b98ff93e8940a8c4e690e66b41dfc011d678110'

$depsDir = Split-Path $CacheDir -Parent
$srcParent = Join-Path $depsDir 'src'
$srcDir = Join-Path $srcParent "mbedtls-$mbedVersion"
$buildDir = Join-Path $depsDir "build-mbedtls-$mbedVersion-$Architecture"
$buildSrvDir = Join-Path $depsDir "build-mbedtls-srv-$mbedVersion-$Architecture"
$stampFile = Join-Path $InstallDir '.tailrtc-mbedtls-stamp'

$configHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $configFile).Hash.ToLowerInvariant()
$altFiles = Get-ChildItem -LiteralPath $cngAltDir -Filter '*.h' | Sort-Object Name
$altHash = (($altFiles | ForEach-Object { "$($_.Name):$((Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash.ToLowerInvariant())" }) -join ',')
$scriptHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $PSCommandPath).Hash.ToLowerInvariant()
$expectedStamp = "${mbedVersion}:${mbedSha256}:${configHash}:${altHash}:${scriptHash}:windows-${Architecture}-mt-cng:$($toolchain.CacheKey)"

if ((Test-Path -LiteralPath (Join-Path $InstallDir 'lib\mbedtls.lib')) -and
    (Test-Path -LiteralPath (Join-Path $InstallDir 'lib\mbedtls_srv.lib')) -and
    (Test-Path -LiteralPath (Join-Path $InstallDir 'lib\mbedx509.lib')) -and
    (Test-Path -LiteralPath (Join-Path $InstallDir 'lib\mbedcrypto.lib')) -and
    (Test-Path -LiteralPath (Join-Path $InstallDir 'include\mbedtls\build_info.h')) -and
    (Test-Path -LiteralPath $stampFile) -and
    ((Get-Content -Raw -LiteralPath $stampFile).Trim() -eq $expectedStamp)) {
    Write-Output "Minimal Mbed TLS $mbedVersion is already up to date at $InstallDir"
    exit 0
}

New-Item -ItemType Directory -Force $CacheDir, $srcParent | Out-Null
$tarballPath = Join-Path $CacheDir $tarballName

if (Test-Path -LiteralPath $tarballPath) {
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $tarballPath).Hash.ToLowerInvariant()
    if ($actual -ne $mbedSha256) {
        Write-Warning "Cached tarball checksum mismatch; re-downloading..."
        Remove-Item -LiteralPath $tarballPath -Force
    }
}

if (!(Test-Path -LiteralPath $tarballPath)) {
    Write-Output "Downloading Mbed TLS $mbedVersion..."
    $tmpTar = "$tarballPath.tmp.$PID"
    & curl.exe -fLsS --retry 3 --retry-delay 2 -o $tmpTar $mbedUrl
    if ($LASTEXITCODE -ne 0) {
        Remove-Item -LiteralPath $tmpTar -Force -ErrorAction SilentlyContinue
        throw "Failed to download $mbedUrl"
    }
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $tmpTar).Hash.ToLowerInvariant()
    if ($actual -ne $mbedSha256) {
        Remove-Item -LiteralPath $tmpTar -Force -ErrorAction SilentlyContinue
        throw "SHA-256 mismatch for $tarballName (expected $mbedSha256, got $actual)"
    }
    Move-Item -LiteralPath $tmpTar -Destination $tarballPath -Force
}

if (Test-Path -LiteralPath $srcDir) { Remove-Item -LiteralPath $srcDir -Recurse -Force }
if (Test-Path -LiteralPath $buildDir) { Remove-Item -LiteralPath $buildDir -Recurse -Force }
if (Test-Path -LiteralPath $buildSrvDir) { Remove-Item -LiteralPath $buildSrvDir -Recurse -Force }

Write-Output "Extracting Mbed TLS $mbedVersion..."
& tar.exe -xjf $tarballPath -C $srcParent
if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath (Join-Path $srcDir 'CMakeLists.txt'))) {
    throw "Failed to extract $tarballPath"
}

Copy-Item -LiteralPath $configFile -Destination (Join-Path $srcDir 'include\mbedtls\mbedtls_config.h') -Force
foreach ($alt in $altFiles) {
    Copy-Item -LiteralPath $alt.FullName -Destination (Join-Path $srcDir "include\mbedtls\$($alt.Name)") -Force
}

$cFlags = '/O1 /Ob0 /Gy /Gw /GL /DNDEBUG'
Write-Output "Configuring minimal Mbed TLS $mbedVersion ($Architecture)..."
& cmake -S $srcDir -B $buildDir -G $toolchain.Generator -A $Architecture -T $toolchain.Toolset `
    "-DCMAKE_GENERATOR_INSTANCE=$($toolchain.Instance)" `
    "-DCMAKE_POLICY_DEFAULT_CMP0091=NEW" `
    "-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded" `
    "-DCMAKE_INSTALL_PREFIX=$InstallDir" `
    "-DCMAKE_C_FLAGS_RELEASE=$cFlags" `
    "-DCMAKE_C_FLAGS_MINSIZEREL=$cFlags" `
    "-DCMAKE_STATIC_LINKER_FLAGS_RELEASE=/LTCG" `
    "-DCMAKE_STATIC_LINKER_FLAGS_MINSIZEREL=/LTCG" `
    "-DENABLE_TESTING=OFF" `
    "-DENABLE_PROGRAMS=OFF" `
    "-DUSE_STATIC_MBEDTLS_LIBRARY=ON" `
    "-DUSE_SHARED_MBEDTLS_LIBRARY=OFF" `
    "-DMBEDTLS_FATAL_WARNINGS=OFF"
if ($LASTEXITCODE -ne 0) { throw 'CMake configure failed for Mbed TLS' }

Write-Output "Building minimal Mbed TLS $mbedVersion..."
& cmake --build $buildDir --config MinSizeRel --parallel
if ($LASTEXITCODE -ne 0) { throw 'CMake build failed for Mbed TLS' }

if (Test-Path -LiteralPath $InstallDir) { Remove-Item -LiteralPath $InstallDir -Recurse -Force }
& cmake --install $buildDir --config MinSizeRel
if ($LASTEXITCODE -ne 0) { throw 'CMake install failed for Mbed TLS' }

# Build DTLS-server-only mbedtls_srv.lib (omits MBEDTLS_SSL_CLI_C for Windows Host binary)
$cFlagsSrv = "$cFlags /DTAILRTC_DTLS_SERVER_ONLY=1"
Write-Output "Configuring DTLS-server-only Mbed TLS $mbedVersion ($Architecture)..."
& cmake -S $srcDir -B $buildSrvDir -G $toolchain.Generator -A $Architecture -T $toolchain.Toolset `
    "-DCMAKE_GENERATOR_INSTANCE=$($toolchain.Instance)" `
    "-DCMAKE_POLICY_DEFAULT_CMP0091=NEW" `
    "-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded" `
    "-DCMAKE_C_FLAGS_RELEASE=$cFlagsSrv" `
    "-DCMAKE_C_FLAGS_MINSIZEREL=$cFlagsSrv" `
    "-DCMAKE_STATIC_LINKER_FLAGS_RELEASE=/LTCG" `
    "-DCMAKE_STATIC_LINKER_FLAGS_MINSIZEREL=/LTCG" `
    "-DENABLE_TESTING=OFF" `
    "-DENABLE_PROGRAMS=OFF" `
    "-DUSE_STATIC_MBEDTLS_LIBRARY=ON" `
    "-DUSE_SHARED_MBEDTLS_LIBRARY=OFF" `
    "-DMBEDTLS_FATAL_WARNINGS=OFF"
if ($LASTEXITCODE -ne 0) { throw 'CMake configure failed for server-only Mbed TLS' }

Write-Output "Building DTLS-server-only mbedtls_srv.lib..."
& cmake --build $buildSrvDir --config MinSizeRel --target mbedtls --parallel
if ($LASTEXITCODE -ne 0) { throw 'CMake build failed for server-only Mbed TLS' }

$srvLib = Join-Path $buildSrvDir 'library\MinSizeRel\mbedtls.lib'
if (!(Test-Path -LiteralPath $srvLib)) {
    throw "Missing built server-only library at $srvLib"
}
Copy-Item -LiteralPath $srvLib -Destination (Join-Path $InstallDir 'lib\mbedtls_srv.lib') -Force

Copy-Item -LiteralPath $configFile -Destination (Join-Path $InstallDir 'include\mbedtls\mbedtls_config.h') -Force
foreach ($alt in $altFiles) {
    Copy-Item -LiteralPath $alt.FullName -Destination (Join-Path $InstallDir "include\mbedtls\$($alt.Name)") -Force
}
Set-Content -LiteralPath $stampFile -Value $expectedStamp -NoNewline
Remove-Item -LiteralPath $buildDir -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $buildSrvDir -Recurse -Force -ErrorAction SilentlyContinue

Write-Output "Installed minimal Mbed TLS $mbedVersion to $InstallDir"
Get-ChildItem (Join-Path $InstallDir 'lib\mbed*.lib') | Select-Object Name, Length | Format-Table -AutoSize
