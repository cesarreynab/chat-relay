[CmdletBinding()]
param(
    [string]$Python = 'python.exe',
    [switch]$NoLaunch,
    [switch]$NoShortcuts,
    # Used by the app's updater: log to update.log and restart in the notification area only.
    # Every release's installer must accept this switch.
    [switch]$Background
)

$ErrorActionPreference = 'Stop'

function Get-ChatRelayProcess([string]$Directory) {
    $prefix = [IO.Path]::GetFullPath($Directory).TrimEnd('\') + '\'
    # Matches ChatRelay.exe and the pythonw.exe of releases before 0.2.0, whose command line names the venv.
    Get-CimInstance Win32_Process | Where-Object {
        $_.ProcessId -ne $PID -and (
            ($_.ExecutablePath -and $_.ExecutablePath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) -or
            ($_.CommandLine -and $_.CommandLine -match 'chat_relay' -and
                $_.CommandLine.IndexOf($prefix, [StringComparison]::OrdinalIgnoreCase) -ge 0))
    }
}

function Stop-ChatRelay([string]$Directory) {
    if (-not (Get-ChatRelayProcess $Directory)) { return }
    # The app finishes any sync in progress and exits when this file appears.
    $request = Join-Path $Directory 'quit-request'
    New-Item -ItemType File -Path $request -Force | Out-Null
    # Allow time to finish exporting or importing a large chat.
    $deadline = (Get-Date).AddSeconds(180)
    while ((Get-ChatRelayProcess $Directory) -and (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 500
    }
    if (Get-ChatRelayProcess $Directory) {
        Remove-Item -LiteralPath $request -Force -ErrorAction SilentlyContinue
        throw 'Chat Relay is still running. Quit it from the notification area icon, then run this script again.'
    }
}

$installDirectory = if ($env:CHAT_RELAY_HOME) { $env:CHAT_RELAY_HOME } else {
    Join-Path $env:LOCALAPPDATA 'ChatRelay'
}
New-Item -ItemType Directory -Path $installDirectory -Force | Out-Null
$installDirectory = (Resolve-Path -LiteralPath $installDirectory).Path
if ($Background) {
    Start-Transcript -Path (Join-Path $installDirectory 'update.log') -Force | Out-Null
}

$source = Join-Path $PSScriptRoot 'ChatRelay'
if (-not (Test-Path -LiteralPath (Join-Path $source 'ChatRelay.exe'))) {
    # A source checkout has no executable yet: build it.
    & (Join-Path $PSScriptRoot 'Build.ps1') -Python $Python
    $source = Join-Path $PSScriptRoot 'dist\ChatRelay'
}

$programDirectory = Join-Path $installDirectory 'program'
$executable = Join-Path $programDirectory 'ChatRelay.exe'
$incoming = Join-Path $installDirectory 'program.new'
$previous = Join-Path $installDirectory 'program.old'
# Copy while the current version keeps running, so it is only stopped for the swap.
foreach ($stale in $incoming, $previous) {
    Remove-Item -LiteralPath $stale -Recurse -Force -ErrorAction SilentlyContinue
}
Copy-Item -LiteralPath $source -Destination $incoming -Recurse

$stopped = $false
try {
    Stop-ChatRelay $installDirectory
    $stopped = $true
    if (Test-Path -LiteralPath $programDirectory) {
        Rename-Item -LiteralPath $programDirectory -NewName 'program.old'
    }
    try {
        Rename-Item -LiteralPath $incoming -NewName 'program'
    } catch {
        if (Test-Path -LiteralPath $previous) { Rename-Item -LiteralPath $previous -NewName 'program' }
        throw
    }
    Remove-Item -LiteralPath $previous -Recurse -Force -ErrorAction SilentlyContinue
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Uninstall.ps1') -Destination $installDirectory -Force
    # Files of the Python-based releases. Settings, state and the log stay where they are.
    foreach ($legacy in 'app', 'venv', 'ChatRelay.ico') {
        Remove-Item -LiteralPath (Join-Path $installDirectory $legacy) -Recurse -Force -ErrorAction SilentlyContinue
    }
} finally {
    # Whatever happened after stopping it, bring back the version that is now in place.
    if ($stopped -and $Background -and (Test-Path -LiteralPath $executable)) {
        Start-Process -FilePath $executable -WorkingDirectory $programDirectory
    }
}

$version = Get-Content -LiteralPath (Join-Path $programDirectory 'version.txt') -ErrorAction SilentlyContinue
if (-not $NoShortcuts) {
    $shell = New-Object -ComObject WScript.Shell
    foreach ($shortcut in @(
        @{ Folder = [Environment]::GetFolderPath('Programs'); Arguments = '--settings' }
        @{ Folder = [Environment]::GetFolderPath('Startup'); Arguments = '' }
    )) {
        $link = $shell.CreateShortcut((Join-Path $shortcut.Folder 'Chat Relay.lnk'))
        $link.TargetPath = $executable
        $link.Arguments = $shortcut.Arguments
        $link.WorkingDirectory = $programDirectory
        $link.IconLocation = "$executable,0"
        $link.Description = 'Chat Relay'
        $link.Save()
    }
}

$uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ChatRelay'
New-Item -Path $uninstallKey -Force | Out-Null
$uninstaller = Join-Path $installDirectory 'Uninstall.ps1'
foreach ($entry in @{
    DisplayName = 'Chat Relay'
    DisplayVersion = "$version"
    Publisher = 'Chat Relay'
    DisplayIcon = "$executable,0"
    InstallLocation = $installDirectory
    UninstallString = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$uninstaller`""
}.GetEnumerator()) {
    Set-ItemProperty -Path $uninstallKey -Name $entry.Key -Value $entry.Value
}
foreach ($flag in 'NoModify', 'NoRepair') {
    Set-ItemProperty -Path $uninstallKey -Name $flag -Value 1 -Type DWord
}

if (-not $NoLaunch -and -not $Background) {
    Start-Process -FilePath $executable -ArgumentList '--settings' -WorkingDirectory $programDirectory
}
Write-Output "Chat Relay $version installed in $programDirectory"
if ($Background) {
    Stop-Transcript | Out-Null
}
