#requires -Version 7.0
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$BundleDirectory,
  [Parameter(Mandatory)][string]$OutputDirectory,
  [Parameter(Mandatory)][string]$CompilerPath
)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') {
  throw 'Build the Windows preview installer on Windows.'
}

$bundle = Get-Item -LiteralPath $BundleDirectory
$compiler = Get-Item -LiteralPath $CompilerPath
$destination = (New-Item -ItemType Directory -Path $OutputDirectory -Force).FullName
if (!$bundle.PSIsContainer -or $compiler.PSIsContainer -or
    $compiler.Name -ne 'ISCC.exe') {
  throw 'Provide the Windows Release bundle directory and the path to ISCC.exe.'
}
$signature = Get-AuthenticodeSignature -LiteralPath $compiler.FullName
if ($signature.Status -ne 'Valid' -or
    $signature.SignerCertificate.GetNameInfo(
      [Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false
    ) -ne 'Pyrsys B.V.') {
  throw 'Use the official Authenticode-verified Inno Setup compiler.'
}
$compilerHash = 'E0F9F1DC32032650C6629F6DEE41EB6D20BA140E4E3C07C25D8A24F9BA781644'
if ((Get-FileHash -LiteralPath $compiler.FullName -Algorithm SHA256).Hash -ne $compilerHash) {
  throw 'The compiler does not match the official Inno Setup 7.1.1 x64 distribution.'
}
$versionOutput = (& $compiler.FullName --version | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $versionOutput -ne '7.1.1') {
  throw "The Windows preview uses Inno Setup 7.1.1. Found '$versionOutput'."
}

$required = @(
  'manjian.exe',
  'flutter_windows.dll',
  'comicnotes_editorial_native_plugin.dll',
  'file_selector_windows_plugin.dll',
  'sqlite3_flutter_libs_plugin.dll',
  'sqlite3.dll',
  'dartjni.dll',
  'msvcp140.dll',
  'vcruntime140.dll',
  'vcruntime140_1.dll',
  'data/app.so',
  'data/icudtl.dat',
  'licenses/WebView2/LICENSE.txt',
  'licenses/WebView2/NOTICE.txt'
)
foreach ($path in $required) {
  if (!(Test-Path -LiteralPath (Join-Path $bundle.FullName $path) -PathType Leaf)) {
    throw "The Release bundle is missing $path."
  }
}
if (!(Test-Path -LiteralPath (Join-Path $bundle.FullName 'data/flutter_assets') -PathType Container)) {
  throw 'The Release bundle is missing data/flutter_assets.'
}

$app = Get-Item -LiteralPath (Join-Path $bundle.FullName 'manjian.exe')
$pe = [IO.BinaryReader]::new([IO.File]::OpenRead($app.FullName))
try {
  if ($pe.ReadUInt16() -ne 0x5a4d) {
    throw 'manjian.exe is not a PE image.'
  }
  $pe.BaseStream.Position = 0x3c
  $pe.BaseStream.Position = $pe.ReadUInt32()
  if ($pe.ReadUInt32() -ne 0x4550 -or $pe.ReadUInt16() -ne 0x8664) {
    throw 'This installer requires a Windows x64 Release build.'
  }
} finally {
  $pe.Dispose()
}

$version = $app.VersionInfo.ProductVersion
$versionPattern = '^(?<major>\d{1,5})\.(?<minor>\d{1,5})\.(?<patch>\d{1,5})(?:-[A-Za-z0-9.-]+)?\+(?<build>\d{1,5})$'
if ($version -notmatch $versionPattern) {
  throw "The Manjian bundle has an invalid version '$version'."
}
$versionParts = $Matches.major, $Matches.minor, $Matches.patch, $Matches.build
if ($versionParts | Where-Object { [int]$_ -gt 65535 }) {
  throw "The Manjian version '$version' exceeds Windows PE version limits."
}
$windowsVersion = $versionParts -join '.'
$baseName = "Manjian-$version-windows-x64-preview-setup"
$setup = Join-Path $destination ($baseName + '.exe')
if (Test-Path -LiteralPath $setup) {
  throw "The output already exists. Choose a fresh output directory: $setup"
}

& $compiler.FullName @(
  '--no-ide-signtools'
  "--output-dir=$destination"
  "--output-filename=$baseName"
  "--define=BundleDir=$($bundle.FullName)"
  "--define=AppVersion=$version"
  "--define=WindowsVersion=$windowsVersion"
  (Join-Path $PSScriptRoot 'windows/Manjian.iss')
)
if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $setup -PathType Leaf)) {
  throw "Building the Windows preview installer failed (ISCC exit $LASTEXITCODE)."
}

Get-FileHash -LiteralPath $setup -Algorithm SHA256
