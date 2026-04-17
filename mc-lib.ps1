Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Import-EnvFile {
    param([string]$Path = ".env")
    if (!(Test-Path $Path)) { throw "Env file not found: $Path" }

    Get-Content $Path | ForEach-Object {
        if ($_ -match "^\s*([^#][^=]+)=(.*)$") {
            $n = $matches[1].Trim()
            $v = $matches[2].Trim()
            if ($n -and $v) { Set-Item "Env:$n" $v }
        }
    }

    if (-not $env:DO_TOKEN) { throw "DO_TOKEN missing in .env" }
    $env:DOCTL_ACCESS_TOKEN = $env:DO_TOKEN
}

function Require-Env {
    param([string[]]$Names)
    foreach ($n in $Names) {
        if (-not (Get-Item "Env:$n" -ErrorAction SilentlyContinue)) {
            throw "$n missing in .env"
        }
    }
}

function Get-ActiveDroplet {
    Require-Env @("DROPLET_TAG","DROPLET_NAME")
    $droplets = doctl compute droplet list --tag-name $env:DROPLET_TAG --output json | ConvertFrom-Json
    $d = $droplets | Where-Object { $_.name -eq $env:DROPLET_NAME } | Select-Object -First 1
    return $d
}

function Get-DropletPublicIp {
    param($Droplet)
    if (-not $Droplet) { throw "Droplet is null" }
    $ip = $Droplet.networks.v4 | Where-Object { $_.type -eq "public" } | Select-Object -First 1 -ExpandProperty ip_address
    if (-not $ip) { throw "No public IP found for droplet $($Droplet.name)" }
    return $ip
}

function Wait-DropletActive {
    param(
        [Parameter(Mandatory=$true)][int]$DropletId,
        [int]$TimeoutSec = 900
    )
    $start = Get-Date
    while ($true) {
        $d = doctl compute droplet get $DropletId --output json | ConvertFrom-Json
        if ($d.status -eq "active") { return $d }

        if (((Get-Date) - $start).TotalSeconds -gt $TimeoutSec) {
            throw "Timeout waiting droplet=$DropletId to become active"
        }
        Start-Sleep -Seconds 5
    }
}

function Wait-ActionComplete {
    param(
        [Parameter(Mandatory=$true)]$ActionId,
        [int]$TimeoutSec = 7200
    )

    $start = Get-Date
    while ($true) {
        $raw = doctl compute action get $ActionId --output json 2>&1

        $a = $null
        try { $a = $raw | ConvertFrom-Json } catch { $a = $null }

        # doctl bisa return array atau object
        $obj = $null
        if ($a -is [System.Array]) {
            if ($a.Count -gt 0) { $obj = $a[0] }
        } else {
            $obj = $a
        }

        if (-not $obj) {
            throw "Failed to read action status. Raw output: $raw"
        }

        # beberapa versi bisa nested: { action: { ... } }
        if ($obj.PSObject.Properties.Name -contains "action") {
            $obj = $obj.action
        }

        $status = $null
        if ($obj.PSObject.Properties.Name -contains "status") {
            $status = $obj.status
        }

        if (-not $status) {
            throw "Action object has no 'status'. Raw JSON: $raw"
        }

        Write-Host "Snapshot action status: $status (actionId=$ActionId)"

        if ($status -eq "completed") { return }
        if ($status -eq "errored") { throw "Action errored (actionId=$ActionId). Raw: $raw" }

        if (((Get-Date) - $start).TotalSeconds -gt $TimeoutSec) {
            throw "Timeout waiting actionId=$ActionId to complete."
        }

        Start-Sleep -Seconds 10
    }
}

function Get-LatestSnapshot {
    Require-Env @("SNAPSHOT_PREFIX")
    $snaps = doctl compute snapshot list --resource droplet --output json | ConvertFrom-Json
    $match = $snaps |
        Where-Object { $_.name -like "$($env:SNAPSHOT_PREFIX)*" } |
        Sort-Object -Property created_at -Descending |
        Select-Object -First 1

    if (-not $match) { throw "No snapshot found with prefix $($env:SNAPSHOT_PREFIX)" }
    return $match
}

function Get-SSHKeyId {
    $keys = doctl compute ssh-key list --output json | ConvertFrom-Json
    $k = $keys | Select-Object -First 1
    if (-not $k) { throw "No SSH key found in DigitalOcean account." }
    return $k.id
}

function Resolve-McrconPath {
    $local = Join-Path (Get-Location) "mcrcon.exe"
    if (Test-Path $local) { return $local }
    $cmd = Get-Command "mcrcon.exe" -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Get-EnvValue {
    param([Parameter(Mandatory=$true)][string]$Name, [string]$Path = ".env")
    if (!(Test-Path $Path)) { return $null }
    $line = Get-Content $Path | Where-Object { $_ -match "^\s*$Name\s*=" } | Select-Object -First 1
    if (-not $line) { return $null }
    return $line.ToString().Split("=", 2)[1].Trim()
}