. "$PSScriptRoot\mc-lib.ps1"
Import-EnvFile

$droplet = Get-ActiveDroplet
if (-not $droplet) {
    Write-Host "NO DROPLET"
    exit 0
}

$ip = Get-DropletPublicIp $droplet
Write-Host $ip