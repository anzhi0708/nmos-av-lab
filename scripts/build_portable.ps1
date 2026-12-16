param(
    [string] $RegistryPackage,
    [string] $FfmpegPath = (Get-Command ffmpeg.exe -CommandType Application -ErrorAction Stop).Source,
    [switch] $SkipBuild
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$app = Join-Path $root 'apps\studio'
$release = Join-Path $app 'build\windows\x64\runner\Release'
$ff = Get-Item -LiteralPath $FfmpegPath
$distribution = $ff.Directory.Parent.FullName
if (!$RegistryPackage) {
    $matchesFound = @(Get-Item "$env:USERPROFILE\.conan2\p\nmos-*\p\bin\Release\nmos-cpp-registry.exe" -ErrorAction SilentlyContinue)
    if ($matchesFound.Count -ne 1) { throw 'Specify -RegistryPackage with the x64 Conan package root containing bin\Release and licenses' }
    $RegistryPackage = $matchesFound[0].Directory.Parent.Parent.FullName
}
$registry = Get-Item -LiteralPath "$RegistryPackage\bin\Release\nmos-cpp-registry.exe"
$finder = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $finder -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$vs) { throw 'Visual Studio C++ x64 tools required' }
$dump = Get-Item "$vs\VC\Tools\MSVC\*\bin\Hostx64\x64\dumpbin.exe" | Sort-Object FullName | Select-Object -Last 1
$crt = Get-Item "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" | Sort-Object FullName | Select-Object -Last 1
if (!$dump -or !$crt) { throw 'Missing dumpbin or release CRT' }

if (!$SkipBuild) {
    Push-Location $app
    $oldCL = $env:CL
    try {
        $env:CL = "$oldCL /utf-8"
        flutter build windows --release
        if ($LASTEXITCODE) { throw 'Flutter build failed' }
    } finally {
        $env:CL = $oldCL
        Pop-Location
    }
}

$out = Join-Path $root "build\portable\$(Get-Date -Format yyyyMMdd-HHmmss-fff)"
$stage = Join-Path $out 'NMOS-Studio-win-x64'
$notices = New-Item -ItemType Directory -Path "$stage\licenses"
# ANGLE's debug zlib and the unused JNI bridge need debug CRT and Java.
# Verify below that no shipped executable or library imports either one.
Get-ChildItem -LiteralPath $release -File | Where-Object {
    $_.Extension -in '.dll', '.exe' -and $_.Name -notin 'zlib.dll','dartjni.dll'
} | Copy-Item -Destination $stage
Copy-Item -LiteralPath "$release\data" -Destination $stage -Recurse
# Flutter's packaged manifest has DLL names, the build manifest has host paths.
$manifest = "$stage\data\flutter_assets\NativeAssetsManifest.json"
$native = (Get-Content -Raw $manifest | ConvertFrom-Json).'native-assets'.windows_x64
foreach ($entry in $native.PSObject.Properties) {
    $dll = $entry.Value[1]
    if ($dll -ne [IO.Path]::GetFileName($dll) -or !(Test-Path -LiteralPath "$stage\$dll" -PathType Leaf)) {
        throw "Invalid native asset $dll"
    }
}
Copy-Item $manifest "$stage\native_assets.json"
foreach ($dll in 'msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll','concrt140.dll') {
    Copy-Item -LiteralPath (Join-Path $crt.FullName $dll) -Destination $stage
}
Copy-Item -LiteralPath $ff.FullName -Destination "$stage\ffmpeg.exe"
Copy-Item -LiteralPath $registry.FullName -Destination $stage
Copy-Item -LiteralPath "$RegistryPackage\licenses\LICENSE" -Destination "$notices\nmos-cpp-LICENSE.txt"
Copy-Item -LiteralPath "$RegistryPackage\conaninfo.txt" -Destination "$notices\nmos-cpp-build.txt"
Copy-Item "$distribution\LICENSE" "$notices\FFmpeg-LICENSE.txt"
Copy-Item "$distribution\README.txt" "$notices\FFmpeg-README.txt"
Copy-Item "$root\docs\THIRD_PARTY_LICENSES.md" $notices
Copy-Item "$root\docs\WINDOWS_PORTABLE.md" "$stage\README.md"
Set-Content "$stage\studio.portable" 'Use bundled FFmpeg only' -Encoding ascii

foreach ($item in 'studio.exe','nmos-cpp-registry.exe','flutter_windows.dll','libmpv-2.dll','data\app.so','data\icudtl.dat') {
    if (!(Test-Path "$stage\$item")) { throw "Missing $item" }
}
foreach ($file in Get-ChildItem $stage -File | Where-Object Extension -in '.dll','.exe') {
    $imports = & $dump.FullName /dependents $file.FullName
    if ($LASTEXITCODE) { throw "Cannot inspect $file" }
    foreach ($line in $imports) {
        $dll = $line.Trim()
        if ($dll -notmatch '^[\w.-]+\.dll$' -or $dll -match '^(api|ext)-ms-') { continue }
        if ($dll -match '^(ucrtbased|(?:msvcp|vcruntime)\d+(_\d+)?d|zlib|dartjni|jvm)\.dll$') {
            throw "$file requires unexpected $dll"
        }
        if (Test-Path -LiteralPath "$stage\$dll") { continue }
        if ($dll -match '^(msvcp|vcruntime|concrt|avcodec|avformat|avutil)' -or
            !(Test-Path -LiteralPath "$env:SystemRoot\System32\$dll")) {
            throw "$file needs missing $dll"
        }
    }
}
& "$stage\ffmpeg.exe" -v error -f lavfi -i testsrc2 -frames:v 1 -c:v libx264 -f null -
if ($LASTEXITCODE) { throw 'FFmpeg x264 test failed' }
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($stage, "$stage.zip", 'Fastest', $true)
Get-FileHash "$stage.zip" | Format-List
