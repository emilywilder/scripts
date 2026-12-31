#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

# bin/podman-update.ps1 against fake scoop and podman commands, so this runs on any platform. The fakes are functions,
# which PowerShell finds before programs, and the tool runs in this process.

BeforeAll {
  $bin = $env:SCRIPTS_BIN ? $env:SCRIPTS_BIN : (Join-Path $PSScriptRoot '../bin')
  $tool = Join-Path $bin 'podman-update.ps1'

  function global:scoop {
    $fake = $global:Fake
    $fake.Calls.Add("scoop $args")
    if ($WhatIfPreference) { $fake.WhatIfInScoop = $true }
    $global:LASTEXITCODE = 0
    switch -Wildcard ("$args") {
      'list*' {
        if ($fake.Version) {
          [pscustomobject]@{ Name = 'podman'; Version = $fake.Version; Info = $fake.Held ? 'Held package' : '' }
        }
      }
      'status*' {
        [pscustomobject]@{ Name = 'other'; 'Latest Version' = '9.9' }
        if ($fake.Version -ne $fake.Latest) {
          [pscustomobject]@{ Name = 'podman'; 'Latest Version' = $fake.Latest }
        }
      }
      'download*' { $global:LASTEXITCODE = $fake.DownloadExit }
      'unhold*' { $fake.Held = $false }
      'hold*' { $fake.Held = $true }
      'update podman' {
        $env:PODMAN_CONNECTIONS_CONF = $null
        if (-not $fake.Held -and -not $fake.SkipUpdate) { $fake.Version = $fake.Latest }
      }
    }
  }

  function global:podman {
    $fake = $global:Fake
    $fake.Calls.Add("podman $args")
    $global:LASTEXITCODE = 0
    $storage = $args[0] -eq '--connection' ? ($args[1] -like '*-root' ? 'rootful' : 'rootless') : ''
    $command = $storage ? "$($args[2..9])" : "$args"
    if ($storage -and -not $fake.Running) {
      $global:LASTEXITCODE = 125
      return
    }
    switch -Wildcard ($command) {
      $fake.FailOn { $global:LASTEXITCODE = 125; return }
      'machine list*' { ConvertTo-Json -InputObject @($fake.Machines | ForEach-Object { @{ Name = $_; VMType = $fake.VMType } }) }
      'machine inspect*' {
        ConvertTo-Json -InputObject @(@{
            Name = $args[2]; State = $fake.Running ? 'running' : 'stopped'
            Rootful = $fake.Rootful; UserModeNetworking = $false
          })
      }
      'machine start*' { $fake.Running = $true }
      'machine stop*' { $fake.Running = $false }
      'machine rm*' { $fake.Machines = @(); $fake.Running = $false }
      'machine init*' { $fake.Machines = @($args[-1]); $fake.InitConnections = $env:PODMAN_CONNECTIONS_CONF }
      # Like a program, print nothing rather than a $null when there is nothing to list
      'ps *' { $fake.Containers[$storage] | Where-Object { $_ } }
      'volume ls*' { $fake.Volumes[$storage] | Where-Object { $_ } }
      'secret ls*' { $fake.Secrets[$storage] | Where-Object { $_ } }
      'images*' { ConvertTo-Json -InputObject @($fake.Images[$storage] | Where-Object { $_ }) }
    }
  }

  # Run the tool, and return everything it printed
  function Invoke-Tool {
    $output = & $tool @args *>&1 | Out-String
    $global:Fake.Exit = $LASTEXITCODE
    $output
  }

  # The calls that change something, in order
  function Get-Change {
    @($global:Fake.Calls -match '^(podman machine (start|stop|rm|init)|scoop (download|hold|unhold|update podman))')
  }
}

AfterAll {
  Remove-Item -Path Function:\scoop, Function:\podman
  Remove-Variable -Name Fake -Scope Global
}

Describe 'podman-update' {
  BeforeEach {
    $savedConnections = $env:PODMAN_CONNECTIONS_CONF
    $env:PODMAN_CONNECTIONS_CONF = 'connections.json'
    # A running, empty, rootless machine, and an update that works
    $global:Fake = @{
      Calls = [System.Collections.Generic.List[string]]::new()
      Version = '6.2.1'; Latest = '6.3.0'; Held = $true
      WhatIfInScoop = $false; DownloadExit = 0; SkipUpdate = $false; FailOn = 'nothing'
      Machines = @('podman-machine-default'); VMType = 'wsl'; Running = $true; Rootful = $false
      Containers = @{}; Volumes = @{}; Secrets = @{}
      Images = @{ rootless = @(@{ Id = 'aaaaaaaaaaaaaaaa'; Names = @('docker.io/library/alpine:edge') }) }
    }
  }

  AfterEach {
    $env:PODMAN_CONNECTIONS_CONF = $savedConnections
  }

  It 'replaces an empty machine around the update' {
    Invoke-Tool | Should -Match 'Updated podman from 6\.2\.1 to 6\.3\.0'
    $Fake.Exit | Should -Be 0
    Get-Change | Should -Be @(
      'scoop download podman'
      'podman machine rm --force podman-machine-default'
      'scoop unhold podman'
      'scoop update podman'
      'scoop hold podman'
      'podman machine init --provider wsl --rootful=false --user-mode-networking=false podman-machine-default'
      'podman machine start podman-machine-default'
    )
    $Fake.InitConnections | Should -Be 'connections.json'
  }

  It 'leaves a machine stopped if it was stopped' {
    $Fake.Running = $false
    Invoke-Tool
    $Fake.Exit | Should -Be 0
    $Fake.Version | Should -Be '6.3.0'
    $Fake.Machines | Should -Be 'podman-machine-default'
    $Fake.Running | Should -BeFalse
  }

  It 'keeps a machine rootful' {
    $Fake.Rootful = $true
    Invoke-Tool
    $Fake.Calls -match 'machine init' | Should -Match '--rootful=true'
  }

  It "doesn't hold podman if it wasn't held" {
    $Fake.Held = $false
    Invoke-Tool
    $Fake.Version | Should -Be '6.3.0'
    $Fake.Calls -match 'hold' | Should -BeNullOrEmpty
  }

  It 'updates podman when there is no machine, and creates none' {
    $Fake.Machines = @()
    Invoke-Tool
    $Fake.Exit | Should -Be 0
    $Fake.Version | Should -Be '6.3.0'
    $Fake.Calls -match 'machine (rm|init|start)' | Should -BeNullOrEmpty
  }

  It 'does nothing when podman is up to date' {
    $Fake.Latest = '6.2.1'
    Invoke-Tool | Should -Match 'is the latest version'
    $Fake.Exit | Should -Be 0
    Get-Change | Should -BeNullOrEmpty
  }

  Context 'with something to keep' {
    It 'refuses for a <Storage> <Kind>' -ForEach @(
      foreach ($storage in 'rootless', 'rootful') {
        @{ Storage = $storage; Kind = 'container'; Field = 'Containers'; Value = 'web (Exited (0) 2 days ago)'; Shown = 'web' }
        @{ Storage = $storage; Kind = 'volume'; Field = 'Volumes'; Value = 'data'; Shown = 'data' }
        @{ Storage = $storage; Kind = 'secret'; Field = 'Secrets'; Value = 'token'; Shown = 'token' }
        @{ Storage = $storage; Kind = 'image'; Field = 'Images'; Value = @{ Id = 'b' * 64; Names = @('localhost/app:latest') }; Shown = 'localhost/app:latest' }
        @{ Storage = $storage; Kind = 'image'; Field = 'Images'; Value = @{ Id = 'c' * 64; Names = $null }; Shown = 'cccccccccccc' }
        @{ Storage = $storage; Kind = 'image'; Field = 'Images'; Value = @{ Id = 'd' * 64; Names = @('docker.io/me/app:1', 'localhost/app:1') }; Shown = 'docker.io/me/app:1, localhost/app:1' }
      }
    ) {
      $Fake[$Field][$Storage] = @($Value)
      Invoke-Tool | Should -Match ([regex]::Escape("$Storage $Kind $Shown"))
      $Fake.Exit | Should -Be 1
      Get-Change | Should -Be 'scoop download podman'
    }

    It 'stops a machine it started' {
      $Fake.Running = $false
      $Fake.Volumes.rootless = @('data')
      Invoke-Tool
      $Fake.Exit | Should -Be 1
      Get-Change | Should -Be @(
        'scoop download podman'
        'podman machine start podman-machine-default'
        'podman machine stop podman-machine-default'
      )
    }
  }

  Context 'when something fails' {
    It "refuses when it can't run: <_>" -ForEach 'ps *', 'volume ls*', 'secret ls*', 'images*', 'machine list*', 'machine inspect*' {
      $Fake.FailOn = $_
      Invoke-Tool | Should -Match 'failed with exit code 125'
      $Fake.Exit | Should -Be 1
      Get-Change | Should -Be 'scoop download podman'
    }

    It 'leaves the machine alone when the download fails' {
      $Fake.DownloadExit = 1
      Invoke-Tool
      $Fake.Exit | Should -Be 1
      Get-Change | Should -Be 'scoop download podman'
    }

    It 'recreates the machine and holds podman when Scoop skips the update' {
      $Fake.SkipUpdate = $true
      Invoke-Tool | Should -Match 'left podman at 6\.2\.1'
      $Fake.Exit | Should -Be 1
      $Fake.Machines | Should -Be 'podman-machine-default'
      $Fake.Running | Should -BeTrue
      $Fake.Held | Should -BeTrue
    }

    It "doesn't update when the machine can't be removed" {
      $Fake.FailOn = 'machine rm*'
      Invoke-Tool
      $Fake.Exit | Should -Be 1
      $Fake.Version | Should -Be '6.2.1'
      $Fake.Calls -match 'machine init' | Should -BeNullOrEmpty
    }

    It 'refuses several machines' {
      $Fake.Machines = @('one', 'two')
      Invoke-Tool | Should -Match 'one, two'
      $Fake.Exit | Should -Be 1
      Get-Change | Should -Be 'scoop download podman'
    }

    It "refuses a machine that isn't in WSL" {
      $Fake.VMType = 'hyperv'
      Invoke-Tool
      $Fake.Exit | Should -Be 1
      Get-Change | Should -Be 'scoop download podman'
    }

    It "refuses when Scoop has no podman" {
      $Fake.Version = $null
      Invoke-Tool | Should -Match 'no podman installed'
      $Fake.Exit | Should -Be 1
      Get-Change | Should -BeNullOrEmpty
    }
  }

  Context 'with -WhatIf' {
    It 'changes nothing' {
      Invoke-Tool -WhatIf
      $Fake.Exit | Should -Be 0
      Get-Change | Should -BeNullOrEmpty
      $Fake.WhatIfInScoop | Should -BeFalse -Because 'Scoop still has to refresh its package list'
    }

    It 'still looks inside a stopped machine, then stops it' {
      $Fake.Running = $false
      $Fake.Volumes.rootless = @('data')
      Invoke-Tool -WhatIf | Should -Match 'rootless volume data'
      $Fake.Exit | Should -Be 1
      $Fake.Running | Should -BeFalse
    }
  }

  It 'shows help with -h' {
    Invoke-Tool -h | Should -Match 'podman-update -WhatIf'
    $Fake.Exit | Should -Be 0
    $Fake.Calls | Should -BeNullOrEmpty
  }
}
