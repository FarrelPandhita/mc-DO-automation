. "$PSScriptRoot\mc-lib.ps1"
Import-EnvFile
Require-Env @("DROPLET_NAME","DROPLET_TAG","DO_REGION","DROPLET_SIZE")

# Jangan create kalau droplet masih ada
$existing = Get-ActiveDroplet
if ($existing) {
    $ip = Get-DropletPublicIp $existing
    Write-Host "Droplet already exists: $($existing.name) IP=$ip" -ForegroundColor Yellow
    exit 0
}

$snap = Get-LatestSnapshot
Write-Host "Using latest snapshot: $($snap.name) created_at=$($snap.created_at) id=$($snap.id)"

$sshKeyId = Get-SSHKeyId

# Create droplet from snapshot and wait
doctl compute droplet create $env:DROPLET_NAME `
  --region $env:DO_REGION `
  --size $env:DROPLET_SIZE `
  --image $snap.id `
  --ssh-keys $sshKeyId `
  --tag-names $env:DROPLET_TAG `
  --enable-monitoring `
  --wait | Out-Null

# Fetch droplet and show IP
$droplet = Get-ActiveDroplet
if (-not $droplet) { throw "Droplet created but not found by tag/name yet." }

$droplet = Wait-DropletActive -DropletId $droplet.id -TimeoutSec 900
$ip = Get-DropletPublicIp $droplet
Write-Host "Droplet is up: $($droplet.name) IP=$ip" -ForegroundColor Green