<#
.SYNOPSIS
  Builds the Meowo native C++ core (meowo_core.dll) and Flutter Windows x64
  release bundle, targeting a lightweight portable ZIP (< 50 MB).

.DESCRIPTION
  Prerequisites on Windows x64:
    - Visual Studio 2022 Build Tools (Desktop development with C++)
    - CMake >= 3.25
    - Flutter SDK (>= 3.27) with `flutter config --enable-windows-desktop`
    - Optional: MuPDF Windows static libs built at `.tools/mupdf/mupdf-1.26.3-source/platform/win32/x64/Release`
      (pass -WithMuPdf:$false for a notes-only core build without MuPDF)
#>
param(
  [switch]$WithMuPdf = $true,
  [string]$MuPdfRoot = ""
)

$ErrorActionPreference = "Stop"
$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$NativeSrc = Join-Path $RepoRoot "packages\meowo_core\native"
$NativeBuild = Join-Path $NativeSrc "build-windows"
$FlutterApp = Join-Path $RepoRoot "apps\meowo"

Write-Host "==> Configuring meowo_core (Windows x64 Release)..."
$cmakeArgs = @(
  "-S", $NativeSrc,
  "-B", $NativeBuild,
  "-A", "x64",
  "-DCMAKE_BUILD_TYPE=Release",
  "-DMEOWO_WITH_MUPDF=$($WithMuPdf.IsPresent ? 'ON' : 'OFF')"
)
if ($MuPdfRoot -ne "") {
  $cmakeArgs += "-DMEOWO_MUPDF_ROOT=$MuPdfRoot"
}
& cmake @cmakeArgs
if ($LASTEXITCODE -ne 0) { throw "CMake configure failed" }

Write-Host "==> Building meowo_core.dll..."
& cmake --build $NativeBuild --config Release --target meowo_core --parallel
if ($LASTEXITCODE -ne 0) { throw "Native core build failed" }

$CoreDll = Join-Path $NativeBuild "Release\meowo_core.dll"
if (-not (Test-Path $CoreDll)) {
  $CoreDll = Join-Path $NativeBuild "meowo_core.dll"
}
if (-not (Test-Path $CoreDll)) {
  throw "Unable to locate built meowo_core.dll"
}

Write-Host "==> Building Flutter Windows x64 release..."
Push-Location $FlutterApp
try {
  & flutter gen-l10n
  & flutter build windows --release
  if ($LASTEXITCODE -ne 0) { throw "Flutter Windows build failed" }
} finally {
  Pop-Location
}

$ReleaseDir = Join-Path $FlutterApp "build\windows\x64\runner\Release"
Copy-Item -Force $CoreDll (Join-Path $ReleaseDir "meowo_core.dll")

$DistDir = Join-Path $RepoRoot "dist"
New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
$ZipPath = Join-Path $DistDir "meowo-1.0.0-alpha.22-windows-x64.zip"
if (Test-Path $ZipPath) { Remove-Item -Force $ZipPath }
Compress-Archive -Path (Join-Path $ReleaseDir "*") -DestinationPath $ZipPath -CompressionLevel Optimal

$SizeMB = [Math]::Round((Get-Item $ZipPath).Length / 1MB, 2)
Write-Host "Built portable Windows x64 bundle: $ZipPath ($SizeMB MB)"
