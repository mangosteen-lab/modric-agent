<#
  Uninstall the modric-agent (Windows). Removes whichever install mode is present —
  the Scheduled Task (background service) and/or the interactive-desktop Startup
  launcher — stops the running agent, then (with confirmation) deletes its directory.

    irm https://raw.githubusercontent.com/mangosteen-lab/modric-agent/master/scripts/uninstall.ps1 | iex

  Run in an ELEVATED PowerShell (Run as Administrator).

  Env overrides:
    MODRIC_AGENT_HOME   install dir (default: C:\Program Files\mangosteen\modric-agent)
    PURGE = yes | no    delete the directory without prompting / keep it
#>
$ErrorActionPreference = 'Stop'

function Log($m)  { Write-Host ">> $m" -ForegroundColor Cyan }
function Warn($m) { Write-Host "!! $m" -ForegroundColor Yellow }

$admin = ([Security.Principal.WindowsPrincipal] `
          [Security.Principal.WindowsIdentity]::GetCurrent() `
         ).IsInRole([Security.Principal.WindowsBuiltinRole]::Administrator)
if (-not $admin) { throw "Please run this in an elevated PowerShell (Run as Administrator)." }

$service    = "modric-agent"
$installDir = if ($env:MODRIC_AGENT_HOME) { $env:MODRIC_AGENT_HOME }
              else { Join-Path ${env:ProgramFiles} "mangosteen\modric-agent" }

# --- 1. remove the Scheduled Task (background-service install) --------------
Log "Removing scheduled task '$service' (if present)"
& schtasks /end    /tn $service 2>$null | Out-Null
& schtasks /delete /tn $service /f 2>$null | Out-Null

# --- 2. remove the interactive-desktop Startup launcher --------------------
$startup = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Startup\StartModricAgent.bat"
if (Test-Path $startup) {
  Remove-Item $startup -Force
  Log "Removed Startup launcher $startup"
}

# --- 3. stop the running agent (interactive loop + its python) -------------
# StartModricAgent.bat is a relaunch loop, so kill the cmd loop and the agent
# process together, otherwise the loop respawns it.
Get-CimInstance Win32_Process |
  Where-Object { $_.CommandLine -and (
      $_.CommandLine -match 'StartModricAgent\.bat' -or $_.CommandLine -match 'app\.main') } |
  ForEach-Object { try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch {} }

# --- 4. optionally delete the install directory ----------------------------
if (Test-Path $installDir) {
  $del = switch -Regex ($env:PURGE) {
    '^(y|yes|1|true)$'  { $true }
    '^(n|no|0|false)$'  { $false }
    default {
      (Read-Host "Delete the agent directory $installDir (config, venv, logs)? [y/N]") -match '^(y|yes)$'
    }
  }
  if ($del) { Remove-Item $installDir -Recurse -Force; Log "Deleted $installDir" }
  else      { Log "Kept $installDir (config + logs preserved)." }
} else {
  Warn "Agent directory $installDir not found."
}

Warn "If you configured Autologon for this worker, it was NOT changed — undo it separately if needed."
Log  "modric-agent uninstalled."
