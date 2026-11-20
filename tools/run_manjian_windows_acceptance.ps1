param(
  [ValidateSet('All', 'Workspace', 'Documents')]
  [string]$Suite = 'All'
)

$ErrorActionPreference = 'Stop'
if (-not $IsWindows -and $env:OS -ne 'Windows_NT') {
  throw 'Run the Windows acceptance suite on Windows.'
}

$repo = Split-Path -Parent $PSScriptRoot
$tempParent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$run = Join-Path $tempParent ('manjian-windows-acceptance-' + [guid]::NewGuid())
$previous = $env:MANJIAN_WINDOWS_TEST_ROOT
$run = (New-Item -Path $run -ItemType Directory).FullName

function Test-Manjian([string]$File, [string]$NamePattern) {
  $arguments = @('test', '--no-pub', '-d', 'windows', '--reporter', 'expanded', $File)
  if ($NamePattern) { $arguments += @('--name', $NamePattern) }
  & flutter @arguments
  if ($LASTEXITCODE -ne 0) { throw "Windows acceptance failed for $File." }
}

Push-Location (Join-Path $repo 'apps/comicnotes')
try {
  $env:MANJIAN_WINDOWS_TEST_ROOT = $run
  if ($Suite -in 'All', 'Workspace') {
    Test-Manjian 'integration_test/windows_workspace_smoke_test.dart'
  }
  if ($Suite -in 'All', 'Documents') {
    Test-Manjian 'integration_test/pdf_smoke_test.dart' '^(remote PDF|Native PDF)'
    Test-Manjian 'integration_test/native_epub_smoke_test.dart'
  }
} finally {
  Pop-Location
  $env:MANJIAN_WINDOWS_TEST_ROOT = $previous
  $resolvedRun = Resolve-Path -LiteralPath $run -ErrorAction SilentlyContinue
  if ($resolvedRun -and
      [IO.Path]::GetDirectoryName($resolvedRun.ProviderPath) -eq $tempParent.TrimEnd('\') -and
      [IO.Path]::GetFileName($resolvedRun.ProviderPath) -like 'manjian-windows-acceptance-*') {
    # WebView2 can release the profile lock just after the runner exits.
    for ($attempt = 0; $attempt -lt 40; $attempt++) {
      try {
        Remove-Item -LiteralPath $resolvedRun.ProviderPath -Recurse -Force
        break
      } catch [System.IO.IOException] {
        $win32Error = $_.Exception.HResult -band 0xffff
        if ($win32Error -notin 32,33 -or $attempt -eq 39) { throw }
        Start-Sleep -Milliseconds 300
        if (-not (Test-Path -LiteralPath $resolvedRun.ProviderPath)) { break }
      }
    }
  }
}
