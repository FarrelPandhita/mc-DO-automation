. "$PSScriptRoot\mc-lib.ps1"
Import-EnvFile
Require-Env @("SSH_USER","SSH_KEY_PATH")

$droplet = Get-ActiveDroplet
if (-not $droplet) { throw "No active droplet found." }
$ip = Get-DropletPublicIp $droplet

# Kill existing ssh processes that forward 25575 (best-effort)
Get-Process ssh -ErrorAction SilentlyContinue | ForEach-Object {
    try {
        $cmd = (Get-CimInstance Win32_Process -Filter "ProcessId=$($_.Id)").CommandLine
        if ($cmd -match "\-L\s*25575:127\.0\.0\.1:25575") { Stop-Process -Id $_.Id -Force }
    } catch {}
}

Write-Host "Opening SSH tunnel to $ip ..."
ssh -i $env:SSH_KEY_PATH `
  -o StrictHostKeyChecking=accept-new `
  -o ExitOnForwardFailure=yes `
  -N -f `
  -L 25575:127.0.0.1:25575 `
  $env:SSH_USER@$ip

Write-Host "Tunnel ready: 127.0.0.1:25575 -> $ip:25575"