. "$PSScriptRoot\mc-lib.ps1"
Import-EnvFile
Require-Env @("SSH_USER","SSH_KEY_PATH","MC_SERVICE","SNAPSHOT_PREFIX")

$droplet = Get-ActiveDroplet
if (-not $droplet) {
    Write-Host "No droplet found to OFF." -ForegroundColor Red
    exit 1
}

$ip = Get-DropletPublicIp $droplet

Write-Host "Stopping MC service via SSH on $ip ..."

# SSH hardening: no prompts, timeout, accept-new hostkey
$sshArgs = @(
    "-i", $env:SSH_KEY_PATH,
    "-o", "BatchMode=yes",
    "-o", "StrictHostKeyChecking=accept-new",
    "-o", "ConnectTimeout=10",
    "-o", "ServerAliveInterval=5",
    "-o", "ServerAliveCountMax=2",
    "$($env:SSH_USER)@$ip",
    "sudo systemctl stop $env:MC_SERVICE || true"
)

$sshOut = & ssh @sshArgs 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Host "WARNING: SSH stop failed (continuing to snapshot). Output:" -ForegroundColor Yellow
    Write-Host $sshOut
} else {
    Write-Host "Service stop command sent."
}

Write-Host "Creating snapshot (waiting until completed)..."
$snapName = "$($env:SNAPSHOT_PREFIX)$(Get-Date -Format 'yyyy-MM-dd-HHmm')"

$respRaw = doctl compute droplet-action snapshot $droplet.id --snapshot-name $snapName --output json 2>&1
$resp = $respRaw | ConvertFrom-Json
$actionId = $resp.id

Write-Host "Snapshot action started: actionId=$actionId name=$snapName"
Wait-ActionComplete -ActionId $actionId -TimeoutSec 7200
Write-Host "Snapshot completed: $snapName"

Write-Host "Destroying droplet..."
doctl compute droplet delete $droplet.id --force
Write-Host "Droplet destroyed. OFF complete."