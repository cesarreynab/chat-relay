[CmdletBinding()]
param(
    [string]$Python = 'python.exe'
)

# Builds dist\ChatRelay\ChatRelay.exe and the release ZIP dist\ChatRelay-<version>.zip.
$ErrorActionPreference = 'Stop'
$pythonCommand = Get-Command $Python -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $pythonCommand) {
    throw 'Building Chat Relay requires Python 3.11 or later with Tcl/Tk on PATH.'
}
& $pythonCommand.Source -c 'import sys, tkinter; sys.exit(sys.version_info < (3, 11))'
if ($LASTEXITCODE -ne 0) {
    throw 'Building Chat Relay requires Python 3.11 or later with Tcl/Tk.'
}

$buildDirectory = Join-Path $PSScriptRoot 'build'
$distDirectory = Join-Path $PSScriptRoot 'dist'
$environmentDirectory = Join-Path $buildDirectory 'venv'
$runtime = Join-Path $environmentDirectory 'Scripts\python.exe'
New-Item -ItemType Directory -Path $buildDirectory -Force | Out-Null
if (-not (Test-Path -LiteralPath $runtime)) {
    & $pythonCommand.Source -m venv $environmentDirectory
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the build environment.' }
}
& $runtime -m pip install --disable-pip-version-check --quiet -r (Join-Path $PSScriptRoot 'requirements.txt') 'pyinstaller==6.16.0'
if ($LASTEXITCODE -ne 0) { throw 'Could not install the build dependencies.' }

Push-Location -LiteralPath $PSScriptRoot
try {
    & $runtime -m unittest discover -s tests
    if ($LASTEXITCODE -ne 0) { throw 'The tests failed. Nothing was built.' }
    $version = & $runtime -c 'import chat_relay; print(chat_relay.__version__)'
    $icon = Join-Path $buildDirectory 'ChatRelay.ico'
    & $runtime -m chat_relay --write-icon $icon
    if ($LASTEXITCODE -ne 0) { throw 'Could not generate the Chat Relay icon.' }

    # PyInstaller cannot use the package's __main__.py as a script because of its relative import.
    $entry = Join-Path $buildDirectory 'ChatRelay.py'
    Set-Content -LiteralPath $entry -Encoding utf8 -Value "from chat_relay.app import main`nmain()"
    & $runtime -m PyInstaller --noconfirm --clean --windowed --name ChatRelay --icon $icon `
        --paths $PSScriptRoot --hidden-import pystray._win32 `
        --workpath (Join-Path $buildDirectory 'pyinstaller') --specpath $buildDirectory `
        --distpath $distDirectory $entry
    if ($LASTEXITCODE -ne 0) { throw 'PyInstaller could not build ChatRelay.exe.' }
    Set-Content -LiteralPath (Join-Path $distDirectory 'ChatRelay\version.txt') -Value $version -Encoding ascii
} finally {
    Pop-Location
}

$executable = Join-Path $distDirectory 'ChatRelay\ChatRelay.exe'
$check = Join-Path $buildDirectory 'check.ico'
Remove-Item -LiteralPath $check -Force -ErrorAction SilentlyContinue
# A windowed executable returns to PowerShell at once unless started with -Wait.
$probe = Start-Process -FilePath $executable -ArgumentList '--write-icon', "`"$check`"" -Wait -PassThru
if ($probe.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $check)) {
    throw 'The built ChatRelay.exe did not start.'
}

$stage = Join-Path $buildDirectory "ChatRelay-$version"
Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path $stage | Out-Null
Copy-Item -LiteralPath (Join-Path $distDirectory 'ChatRelay') -Destination $stage -Recurse
foreach ($file in 'Install.ps1', 'Uninstall.ps1', 'README.md', 'LICENSE') {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file) -Destination $stage
}
$archive = Join-Path $distDirectory "ChatRelay-$version.zip"
Add-Type -AssemblyName System.IO.Compression.FileSystem
# Antivirus scanners briefly lock freshly copied files; retry instead of failing the build.
for ($attempt = 1; ; $attempt++) {
    Remove-Item -LiteralPath $archive -Force -ErrorAction SilentlyContinue
    try {
        [IO.Compression.ZipFile]::CreateFromDirectory($stage, $archive)
        break
    } catch [IO.IOException] {
        if ($attempt -ge 5) { throw }
        Start-Sleep -Seconds 3
    }
}
Write-Output "Built $executable"
Write-Output "Release archive: $archive"
