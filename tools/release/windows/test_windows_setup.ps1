#requires -Version 7.0
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$SetupPath,
  [Parameter(Mandatory)][string]$BundleDirectory
)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') {
  throw 'Run Windows installer acceptance on Windows.'
}
$setup = Get-Item -LiteralPath $SetupPath
$bundle = Get-Item -LiteralPath $BundleDirectory
if ($setup.PSIsContainer -or !$bundle.PSIsContainer -or
    ([string]$setup.VersionInfo.FileDescription).Trim() -ne 'Manjian Windows Installer') {
  throw 'Provide a Manjian preview installer and the Release bundle used to build it.'
}

$definition = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Manjian.iss') -Raw
if ($definition -notmatch '(?m)^AppId=\{\{(?<id>[A-Fa-f0-9-]{36})\}\r?$') {
  throw 'The Manjian installer must have a fixed AppId.'
}
$uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{' + $Matches.id + '}_is1'
if (Test-Path -LiteralPath $uninstallKey) {
  throw 'This Windows account already has a Manjian installation. Use a separate test account.'
}
if (Get-Process -Name 'manjian' -ErrorAction SilentlyContinue) {
  throw 'Close running Manjian windows before installer acceptance.'
}

$temp = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).ProviderPath
$run = (New-Item -ItemType Directory -Path (Join-Path $temp (
  'manjian-windows-setup-' + [guid]::NewGuid()
))).FullName
$app = Join-Path $run 'Program Files/漫笺'
$fixtureRoot = Join-Path $run 'LocalAppData/Manjian'
$quiet = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART')
$shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) '漫笺/漫笺.lnk'
$shortcutBefore = if (Test-Path -LiteralPath $shortcut -PathType Leaf) {
  (Get-FileHash -LiteralPath $shortcut).Hash
}

function Invoke-SetupProcess([string]$Path, [string[]]$Arguments, [string]$Step) {
  $process = Start-Process -FilePath $Path -ArgumentList $Arguments -WindowStyle Hidden -Wait -PassThru
  if ($process.ExitCode -ne 0) {
    throw "$Step failed with exit code $($process.ExitCode)."
  }
}

function Get-InstalledUninstaller {
  $entry = Get-ItemProperty -LiteralPath $uninstallKey
  if ([IO.Path]::GetFullPath($entry.InstallLocation).TrimEnd('\') -ne
      [IO.Path]::GetFullPath($app).TrimEnd('\')) {
    throw 'The uninstall registry entry points outside the acceptance directory.'
  }
  $releaseVersion = (Get-Item -LiteralPath (
    Join-Path $bundle.FullName 'manjian.exe'
  )).VersionInfo.ProductVersion
  if ($entry.DisplayVersion -ne $releaseVersion) {
    throw 'The installed app has an unexpected version.'
  }
  if ($entry.DisplayName -ne '漫笺 (Manjian)') {
    throw 'The installed app has an unexpected display name.'
  }
  $uninstallers = @(Get-ChildItem -LiteralPath $app -Filter 'unins*.exe' -File)
  if ($uninstallers.Count -ne 1) {
    throw 'Expected one Manjian uninstaller in the acceptance directory.'
  }
  $uninstallers[0].FullName
}

function Assert-InstalledBundle {
  $files = @(
    Get-ChildItem -LiteralPath $bundle.FullName -File |
      Where-Object { $_.Extension -eq '.dll' -or $_.Name -in 'manjian.exe','native_assets.json' }
    Get-ChildItem -LiteralPath @(
      (Join-Path $bundle.FullName 'data'), (Join-Path $bundle.FullName 'licenses')
    ) -Recurse -File |
      Where-Object { $_.Extension -notin '.pdb','.dmp' }
  )
  foreach ($source in $files) {
    $relative = $source.FullName.Substring($bundle.FullName.TrimEnd('\').Length + 1)
    $installed = Join-Path $app $relative
    if (!(Test-Path -LiteralPath $installed -PathType Leaf) -or
        (Get-FileHash -LiteralPath $installed).Hash -ne (Get-FileHash -LiteralPath $source.FullName).Hash) {
      throw "The installed payload differs from the Release bundle: $relative."
    }
  }
  Write-Host "Verified $($files.Count) installed payload files against the Release bundle."
}

# Process.MainWindowHandle ignores hidden windows.
if (!('ManjianSetupTest.Window' -as [type])) {
  Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

namespace ManjianSetupTest {
  public static class Window {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr FindWindow(string className, string windowName);
    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool PostMessage(IntPtr window, uint message, UIntPtr wparam, IntPtr lparam);

    public static IntPtr Find(int processId) {
      IntPtr window = FindWindow("Manjian.ComicNotes.Window", null);
      if (window != IntPtr.Zero && GetWindowThreadProcessId(window, out uint owner) != 0
          && owner == (uint)processId) return window;
      return IntPtr.Zero;
    }

    public static bool Close(int processId) {
      IntPtr window = Find(processId);
      return window != IntPtr.Zero && PostMessage(window, 0x0010, UIntPtr.Zero, IntPtr.Zero);
    }
  }
}
"@
}

function Test-InstalledLaunch {
  $launchProfile = (New-Item -ItemType Directory -Path (Join-Path $run 'LaunchLocalAppData')).FullName
  $library = Join-Path $launchProfile 'Manjian/Library'
  $database = Join-Path $library 'comicnotes.sqlite'
  $search = Join-Path $library 'content-search.sqlite'
  $start = [Diagnostics.ProcessStartInfo]::new((Join-Path $app 'manjian.exe'))
  $start.UseShellExecute = $false
  $start.WorkingDirectory = $app
  $start.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
  $start.Environment['LOCALAPPDATA'] = $launchProfile
  $runner = [Diagnostics.Process]::Start($start)
  try {
    $ready = $false
    $elapsed = [Diagnostics.Stopwatch]::StartNew()
    while ($elapsed.Elapsed.TotalSeconds -lt 15) {
      if ($runner.HasExited) {
        throw "The installed executable exited before startup: $($runner.ExitCode)."
      }
      $hasWindow = [ManjianSetupTest.Window]::Find($runner.Id) -ne [IntPtr]::Zero
      $hasLibrary = Test-Path -LiteralPath $database -PathType Leaf
      $hasIndex = Test-Path -LiteralPath $search -PathType Leaf
      if ($hasWindow -and $hasLibrary -and $hasIndex) {
        $ready = $true
        break
      }
      Start-Sleep -Milliseconds 150
    }
    if (!$ready) {
      throw "Installed startup incomplete (window: $hasWindow, library: $hasLibrary, index: $hasIndex)."
    }
  } finally {
    try {
      if (!$runner.HasExited -and
          (![ManjianSetupTest.Window]::Close($runner.Id) -or !$runner.WaitForExit(5000))) {
        $runner.Kill()
        if (!$runner.WaitForExit(5000)) {
          throw 'Could not stop the isolated installed executable.'
        }
      }
    } finally {
      $runner.Dispose()
    }
  }
  $header = [byte[]]::new(16)
  $stream = [IO.File]::OpenRead($database)
  try {
    if ($stream.Read($header, 0, $header.Length) -ne 16 -or
        [Text.Encoding]::ASCII.GetString($header) -ne ('SQLite format 3' + [char]0)) {
      throw 'The installed executable did not initialize a valid library database.'
    }
  } finally {
    $stream.Dispose()
  }
  Write-Host 'Verified the installed executable opened with a new isolated SQLite library.'
}

function Assert-UserData {
  foreach ($file in $fixtures) {
    if (!(Test-Path -LiteralPath $file -PathType Leaf) -or
        [IO.File]::ReadAllText($file) -ne 'manjian-setup-test-state') {
      throw "Installer acceptance changed a synthetic user data file: $file"
    }
  }
}

try {
  $fixtures = @(
    'Library/comicnotes.sqlite'
    'Credentials/test.credential'
    'WebView2/Default/Preferences'
  ) | ForEach-Object {
    $path = Join-Path $fixtureRoot $_
    New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
    [IO.File]::WriteAllText($path, 'manjian-setup-test-state')
    $path
  }
  $setupArgs = $quiet + @(
    '/SP-', '/NOICONS', '/NOCLOSEAPPLICATIONS', ('/DIR="' + $app + '"')
  )
  Invoke-SetupProcess $setup.FullName ($setupArgs + ('/LOG="' + (Join-Path $run 'install.log') + '"')) 'Install'
  $uninstaller = Get-InstalledUninstaller
  Assert-InstalledBundle
  Assert-UserData

  # Force the overlay installation to repair a known damaged program asset.
  [IO.File]::WriteAllText((Join-Path $app 'data/icudtl.dat'), 'damaged-for-test')
  Invoke-SetupProcess $setup.FullName ($setupArgs + ('/LOG="' + (Join-Path $run 'overlay.log') + '"')) 'Overlay install'
  $updatedUninstaller = Get-InstalledUninstaller
  if ($updatedUninstaller -ne $uninstaller) {
    throw 'The overlay installation did not retain the original uninstall entry.'
  }
  Assert-InstalledBundle
  Assert-UserData

  Test-InstalledLaunch
  Invoke-SetupProcess $uninstaller ($quiet + ('/LOG="' + (Join-Path $run 'uninstall.log') + '"')) 'Uninstall'
  if ((Test-Path -LiteralPath $uninstallKey) -or
      (Test-Path -LiteralPath (Join-Path $app 'manjian.exe'))) {
    throw 'Uninstall left the program executable or its uninstall registry entry installed.'
  }
  Assert-UserData
  $shortcutAfter = if (Test-Path -LiteralPath $shortcut -PathType Leaf) {
    (Get-FileHash -LiteralPath $shortcut).Hash
  }
  if ($shortcutBefore -ne $shortcutAfter) {
    throw 'Silent installer acceptance changed the Start menu.'
  }
  Write-Host 'Passed fresh installation, overlay repair, uninstall, and synthetic user data preservation.'
} finally {
  if (Test-Path -LiteralPath $uninstallKey) {
    try {
      $cleanup = Get-InstalledUninstaller
      Invoke-SetupProcess $cleanup $quiet 'Acceptance cleanup uninstall'
    } catch {
      Write-Warning "Acceptance uninstall cleanup failed. Retained test path $run. $($_.Exception.Message)"
    }
  }

  $resolved = Resolve-Path -LiteralPath $run -ErrorAction SilentlyContinue
  if ($resolved -and
      !(Test-Path -LiteralPath $uninstallKey) -and
      [IO.Path]::GetDirectoryName($resolved.ProviderPath) -eq $temp.TrimEnd('\') -and
      [IO.Path]::GetFileName($resolved.ProviderPath) -like 'manjian-windows-setup-*') {
    Remove-Item -LiteralPath $resolved.ProviderPath -Recurse -Force
  }
}
