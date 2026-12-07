[CmdletBinding()]
param(
    # Also delete this device's settings, sync state and log. The shared folder is never touched.
    [switch]$RemoveData
)

$ErrorActionPreference = 'Stop'

function Get-ChatRelayProcess([string]$Directory) {
    $prefix = [IO.Path]::GetFullPath($Directory).TrimEnd('\') + '\'
    Get-CimInstance Win32_Process | Where-Object {
        $_.ProcessId -ne $PID -and (
            ($_.ExecutablePath -and $_.ExecutablePath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) -or
            ($_.CommandLine -and $_.CommandLine -match 'chat_relay' -and
                $_.CommandLine.IndexOf($prefix, [StringComparison]::OrdinalIgnoreCase) -ge 0))
    }
}

function Stop-ChatRelay([string]$Directory) {
    if (-not (Get-ChatRelayProcess $Directory)) { return }
    $request = Join-Path $Directory 'quit-request'
    New-Item -ItemType File -Path $request -Force | Out-Null
    $deadline = (Get-Date).AddSeconds(60)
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
if (-not (Test-Path -LiteralPath $installDirectory)) {
    Write-Output 'Chat Relay is not installed.'
    return
}
$installDirectory = (Resolve-Path -LiteralPath $installDirectory).Path
Stop-ChatRelay $installDirectory

foreach ($folder in [Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Startup')) {
    Remove-Item -LiteralPath (Join-Path $folder 'Chat Relay.lnk') -Force -ErrorAction SilentlyContinue
}
Remove-Item -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ChatRelay' -Recurse -Force -ErrorAction SilentlyContinue

if ($RemoveData) {
    Remove-Item -LiteralPath $installDirectory -Recurse -Force
    Write-Output 'Chat Relay and its local data were removed. The shared folder was not changed.'
} else {
    foreach ($item in 'program', 'program.new', 'program.old', 'updates', 'app', 'venv', 'ChatRelay.ico', 'quit-request', 'Uninstall.ps1') {
        Remove-Item -LiteralPath (Join-Path $installDirectory $item) -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Output "Chat Relay was removed. Settings and sync state remain in $installDirectory."
}
