#!/usr/bin/env pwsh
# platforms: windows
#Requires -Version 7.4

<#
.SYNOPSIS
Update Scoop's podman and replace its podman machine, if the machine holds nothing to keep.

.DESCRIPTION
Podman can't upgrade a machine that runs in WSL, and Scoop's podman package copies the machine's whole disk on every
update. So this removes the machine, updates podman, and creates the machine again with the same name.

It stops before changing anything if the machine holds a container (even a stopped one), a volume, a secret, or an image
with no name or a localhost/ name, which was probably built here. It looks in both the rootless and the rootful storage.
Other images are deleted without asking, since they can be pulled again. An image built here under a registry's name
looks like a pulled one, so push it first.

The new machine keeps the old one's rootful and user-mode networking settings, and is started if the old one was
running. Other changes made inside the machine are lost, such as custom networks. If podman was held in Scoop, it is
held again afterwards.

.EXAMPLE
podman-update
Updates podman if Scoop has a newer version.

.EXAMPLE
podman-update -WhatIf
Says what it would do. It still refreshes Scoop's package list, and starts a stopped machine for as long as it takes to
look inside.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
  # Show this help
  [Alias('h')]
  [switch]$Help
)

# Scoop's scripts run in this process, so they would inherit -WhatIf and 'Stop'
function Invoke-Scoop {
  $WhatIfPreference = $false
  $ErrorActionPreference = 'Continue'
  scoop @args
  if ($LASTEXITCODE -ne 0) {
    throw "scoop $args failed with exit code $LASTEXITCODE"
  }
}

function Invoke-Podman {
  podman @args
  if ($LASTEXITCODE -ne 0) {
    throw "podman $args failed with exit code $LASTEXITCODE"
  }
}

# What would be lost with the machine, one line each
function Get-KeptItem {
  param([string]$Machine)

  # Podman makes both connections for every machine, whichever is the default
  foreach ($connection in $Machine, "$Machine-root") {
    $storage = $connection -eq $Machine ? 'rootless' : 'rootful'
    Invoke-Podman --connection $connection ps --all --format '{{.Names}} ({{.Status}})' |
      ForEach-Object { "$storage container $_" }
    Invoke-Podman --connection $connection volume ls --format '{{.Name}}' |
      ForEach-Object { "$storage volume $_" }
    Invoke-Podman --connection $connection secret ls --format '{{.Name}}' |
      ForEach-Object { "$storage secret $_" }
    Invoke-Podman --connection $connection images --format json |
      ConvertFrom-Json |
      Where-Object { -not $_.Names -or $_.Names -like 'localhost/*' } |
      ForEach-Object { "$storage image $($_.Names ? $_.Names -join ', ' : $_.Id.Substring(0, 12))" }
  }
}

if ($Help) {
  Get-Help -Name $PSCommandPath -Detailed
  exit 0
}

$ErrorActionPreference = 'Stop'
$machine = $null
$started = $false
$removed = $false

try {
  $before = Invoke-Scoop list '^podman$'
  if (-not $before) {
    throw 'Scoop has no podman installed'
  }

  Invoke-Scoop update
  $latest = (Invoke-Scoop status --local | Where-Object Name -EQ 'podman').'Latest Version'
  if (-not $latest) {
    Write-Host "podman $($before.Version) is the latest version in Scoop."
    exit 0
  }

  # Before the machine is touched, so that a failed download changes nothing
  if ($PSCmdlet.ShouldProcess("podman $latest", 'Download')) {
    Invoke-Scoop download podman
  }

  $machines = @(Invoke-Podman machine list --format json | ConvertFrom-Json)
  if ($machines.Count -gt 1) {
    throw "there are several podman machines ($($machines.Name -join ', ')), and this handles only one"
  }
  if ($machines) {
    if ($machines[0].VMType -ne 'wsl') {
      throw "$($machines[0].Name) runs in $($machines[0].VMType), and this handles only WSL machines"
    }
    $machine = Invoke-Podman machine inspect $machines[0].Name | ConvertFrom-Json

    # Podman can't list what a stopped machine holds. The output isn't captured: a helper that outlives this command
    # would hold the pipe open
    if ($machine.State -ne 'running') {
      $started = $true
      Invoke-Podman machine start $machine.Name
    }
    $kept = @(Get-KeptItem -Machine $machine.Name)
    if ($kept) {
      throw "$($machine.Name) holds things to keep, so nothing was updated:`n  $($kept -join "`n  ")"
    }
  }

  $action = $machine ? "Replace the machine $($machine.Name), deleting all its images, and update" : 'Update'
  if ($PSCmdlet.ShouldProcess("podman $($before.Version) to $latest", $action)) {
    # Scoop removes this variable during the update. Podman finds its connections through it
    $connections = $env:PODMAN_CONNECTIONS_CONF
    try {
      if ($machine) {
        $removed = $true
        Invoke-Podman machine rm --force $machine.Name
      }
      # Only when held: on an app that isn't, unhold runs a stray 'continue' that would end this script
      if ($before.Info -like '*Held package*') {
        Invoke-Scoop unhold podman
      }
      Invoke-Scoop update podman
    } finally {
      # Also after a failed update, so there is a machine again and podman is still held
      $env:PODMAN_CONNECTIONS_CONF = $connections
      if ($before.Info -like '*Held package*') {
        Invoke-Scoop hold podman
      }
      if ($machine -and $machine.Name -notin @(Invoke-Podman machine list --format json | ConvertFrom-Json).Name) {
        $rootful = "--rootful=$($machine.Rootful)".ToLower()
        $networking = "--user-mode-networking=$($machine.UserModeNetworking)".ToLower()
        Invoke-Podman machine init --provider wsl $rootful $networking $machine.Name
        if (-not $started) {
          Invoke-Podman machine start $machine.Name
        }
      }
    }

    # Scoop exits with 0 even when it skips an update
    $after = (Invoke-Scoop list '^podman$').Version
    if ($after -ne $latest) {
      throw "Scoop left podman at $after instead of updating it to $latest; see its messages above"
    }
    Write-Host "Updated podman from $($before.Version) to $after."
  }
} catch {
  Write-Host "podman-update: $_" -ForegroundColor Red
  exit 1
} finally {
  if ($started -and -not $removed) {
    Invoke-Podman machine stop $machine.Name
  }
}
