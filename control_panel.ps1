Add-Type -AssemblyName System.Windows.Forms
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ===== STARTUP: force working directory to EXE/script folder =====
try {
    $baseDir = $PSScriptRoot
    if (-not $baseDir) { $baseDir = Split-Path -Parent $MyInvocation.MyCommand.Path }
    if ($baseDir) { Set-Location -LiteralPath $baseDir }
} catch {}

# ===== Logging to file (for EXE) =====
$logDir = Join-Path (Get-Location) "logs"
$logFile = Join-Path $logDir "panel.log"
try { New-Item -ItemType Directory -Force -Path $logDir | Out-Null } catch {}

function Write-PanelLog([string]$msg) {
    try {
        $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        Add-Content -LiteralPath $logFile -Value "[$ts] $msg"
    } catch {}
}

function Show-ErrorBox([string]$msg) {
    Write-PanelLog "ERROR: $msg"
    [System.Windows.Forms.MessageBox]::Show(
        $msg, "MC Control Panel - Error",
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error
    ) | Out-Null
}

function Resolve-Tool([string]$name, [string]$localFile) {
    $localPath = Join-Path (Get-Location) $localFile
    if ($localFile -and (Test-Path $localPath)) { return $localPath }
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

# ===== Hard fail with visible message if startup dependencies missing =====
try {
    Write-PanelLog "Starting control panel. CWD=$(Get-Location)"

    if (!(Test-Path ".env")) { throw ".env not found in $(Get-Location). Put .env next to the EXE." }
    if (!(Test-Path "mc-lib.ps1")) { throw "mc-lib.ps1 not found in $(Get-Location). Put it next to the EXE." }

    # load library
    . (Join-Path (Get-Location) "mc-lib.ps1")

    # verify tools
    $doctl = Resolve-Tool "doctl.exe" ""
    if (-not $doctl) { throw "doctl.exe not found in PATH. Install doctl or add it to PATH." }

    $ssh = Resolve-Tool "ssh.exe" ""
    if (-not $ssh) { throw "ssh.exe not found. Windows OpenSSH Client must be installed." }

    $scp = Resolve-Tool "scp.exe" ""
    if (-not $scp) { throw "scp.exe not found. Windows OpenSSH Client must be installed." }

    $mcrcon = Resolve-McrconPath
    if (-not $mcrcon) {
        # not fatal until user uses RCON, but we log it
        Write-PanelLog "WARN: mcrcon.exe not found now (RCON button will fail unless mcrcon exists)."
    }

    Write-PanelLog "Startup OK. doctl=$doctl ssh=$ssh scp=$scp mcrcon=$mcrcon"
} catch {
    Show-ErrorBox("Startup failed:`r`n$($_.Exception.Message)`r`n`r`nLog: $logFile")
    exit 1
}

# ===== UI =====
$form = New-Object System.Windows.Forms.Form
$form.Text = "Minecraft Server Control Panel"
$form.Size = New-Object System.Drawing.Size(620, 540)
$form.StartPosition = "CenterScreen"
$form.MinimumSize = New-Object System.Drawing.Size(420, 320)
$form.FormBorderStyle = 'Sizable'
$form.Topmost = $true

$logBox = New-Object System.Windows.Forms.TextBox
$logBox.Multiline = $true
$logBox.ScrollBars = "Vertical"
$logBox.Font = New-Object System.Drawing.Font("Consolas", 10)
$logBox.Anchor = 'Top, Bottom, Left, Right'
$logBox.Location = New-Object System.Drawing.Point(10,145)
$logBox.Size = New-Object System.Drawing.Size(580,340)
$form.Controls.Add($logBox)

$label = New-Object System.Windows.Forms.Label
$label.Text = "MC Server Automation (Double Click)"
$label.Location = New-Object System.Drawing.Point(10,115)
$label.Size = New-Object System.Drawing.Size(560,22)
$label.Font = New-Object System.Drawing.Font("Arial", 11, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($label)

function Progress([string]$msg) {
    Write-PanelLog "[LOG] $msg"
    $logBox.AppendText("[LOG] $msg`r`n")
    $logBox.SelectionStart = $logBox.Text.Length
    $logBox.ScrollToCaret()
}
function Success([string]$msg) {
    Write-PanelLog "[OK] $msg"
    $logBox.AppendText("[OK]  $msg`r`n")
    $logBox.SelectionStart = $logBox.Text.Length
    $logBox.ScrollToCaret()
}
function Fail([string]$msg) {
    Write-PanelLog "[ERR] $msg"
    $logBox.AppendText("[ERR] $msg`r`n")
    $logBox.SelectionStart = $logBox.Text.Length
    $logBox.ScrollToCaret()
}

function Get-ActiveIpSafe {
    try {
        Import-EnvFile | Out-Null
        $droplet = Get-ActiveDroplet
        if (-not $droplet) { return $null }
        return (Get-DropletPublicIp $droplet)
    } catch {
        Write-PanelLog "Get-ActiveIpSafe error: $($_.Exception.Message)"
        return $null
    }
}

function Get-Remote-Log {
    Import-EnvFile | Out-Null
    Require-Env @("SSH_USER","SSH_KEY_PATH")

    $droplet = Get-ActiveDroplet
    if (-not $droplet) { return $null }
    $ip = Get-DropletPublicIp $droplet

    $remoteLogPath = Get-EnvValue -Name "MC_LOG_PATH"
    if (-not $remoteLogPath) { throw "MC_LOG_PATH missing in .env" }

    $localPath = Join-Path $env:TEMP "latest.log"
    $scpPath = "C:\Windows\System32\OpenSSH\scp.exe"
    $remote = "$($env:SSH_USER)@${ip}:$remoteLogPath"

    & $scpPath -i $env:SSH_KEY_PATH $remote $localPath 2>&1 | Out-Null
    if (Test-Path $localPath) { return $localPath }
    return $null
}

# ===== Buttons =====

$btnON = New-Object System.Windows.Forms.Button
$btnON.Location = New-Object System.Drawing.Point(10,15)
$btnON.Size = New-Object System.Drawing.Size(260,40)
$btnON.Text = "ON (Create Droplet)"
$btnON.Add_Click({
    $logBox.Clear()
    try {
        Progress "Starting droplet creation..."
        $msg = powershell -ExecutionPolicy Bypass -NoProfile -File (Join-Path (Get-Location) "mc-on_Version2.ps1") 2>&1
        if ($msg) { $logBox.AppendText(($msg -join "`r`n") + "`r`n") }
        Success "Droplet create script finished."
    } catch { Fail $_.Exception.Message }
})
$form.Controls.Add($btnON)

$btnOFF = New-Object System.Windows.Forms.Button
$btnOFF.Location = New-Object System.Drawing.Point(10,65)
$btnOFF.Size = New-Object System.Drawing.Size(260,40)
$btnOFF.Text = "OFF (Snapshot + Destroy)"
$btnOFF.Add_Click({
    $logBox.Clear()
    try {
        Progress "Stopping server and creating snapshot..."
        $msg = powershell -ExecutionPolicy Bypass -NoProfile -File (Join-Path (Get-Location) "mc-off_Version2.ps1") 2>&1
        if ($msg) { $logBox.AppendText(($msg -join "`r`n") + "`r`n") }
        Success "Shutdown and snapshot finished."
    } catch { Fail $_.Exception.Message }
})
$form.Controls.Add($btnOFF)

$btnINFO = New-Object System.Windows.Forms.Button
$btnINFO.Location = New-Object System.Drawing.Point(285,15)
$btnINFO.Size = New-Object System.Drawing.Size(165,40)
$btnINFO.Text = "INFO (IP)"
$btnINFO.Add_Click({
    $logBox.Clear()
    try {
        Progress "Checking droplet IP..."
        $ip = Get-ActiveIpSafe
        if ($ip) { $logBox.Text = $ip; Success "IP found." }
        else { Fail "No droplet/IP found." }
    } catch { Fail $_.Exception.Message }
})
$form.Controls.Add($btnINFO)

$btnTUN = New-Object System.Windows.Forms.Button
$btnTUN.Location = New-Object System.Drawing.Point(460,15)
$btnTUN.Size = New-Object System.Drawing.Size(130,40)
$btnTUN.Text = "TUNNEL (RCON)"
$btnTUN.Add_Click({
    try {
        $tform = New-Object System.Windows.Forms.Form
        $tform.Text = "RCON - Send Command"
        $tform.Size = New-Object System.Drawing.Size(420,180)
        $tform.StartPosition = "CenterScreen"

        $lbl = New-Object System.Windows.Forms.Label
        $lbl.Text = "Enter command to send:"
        $lbl.Location = New-Object System.Drawing.Point(10,20)
        $lbl.Size = New-Object System.Drawing.Size(380,22)
        $tform.Controls.Add($lbl)

        $txtCommand = New-Object System.Windows.Forms.TextBox
        $txtCommand.Location = New-Object System.Drawing.Point(10,50)
        $txtCommand.Size = New-Object System.Drawing.Size(390,20)
        $tform.Controls.Add($txtCommand)

        $btnSend = New-Object System.Windows.Forms.Button
        $btnSend.Text = "Send"
        $btnSend.Location = New-Object System.Drawing.Point(250,85)
        $btnSend.Size = New-Object System.Drawing.Size(70,30)
        $btnSend.Add_Click({
            $tform.Tag = $txtCommand.Text
            $tform.DialogResult = [System.Windows.Forms.DialogResult]::OK
            $tform.Close()
        })
        $tform.Controls.Add($btnSend)

        $btnCancel = New-Object System.Windows.Forms.Button
        $btnCancel.Text = "Cancel"
        $btnCancel.Location = New-Object System.Drawing.Point(330,85)
        $btnCancel.Size = New-Object System.Drawing.Size(70,30)
        $btnCancel.Add_Click({
            $tform.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
            $tform.Close()
        })
        $tform.Controls.Add($btnCancel)

        if ($tform.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }

        $command = [string]$tform.Tag
        if ([string]::IsNullOrWhiteSpace($command)) { Fail "Empty command."; return }

        $logBox.Clear()
        Progress "Opening SSH tunnel..."
        $msg = powershell -ExecutionPolicy Bypass -NoProfile -File (Join-Path (Get-Location) "mc-tunnel_Version2.ps1") 2>&1
        if ($msg) { $logBox.AppendText(($msg -join "`r`n") + "`r`n") }

        $mcrcon = Resolve-McrconPath
        if (-not $mcrcon) { Fail "mcrcon.exe not found."; return }

        Import-EnvFile | Out-Null
        $rconPass = Get-EnvValue -Name "RCON_PASSWORD"
        $rconPort = Get-EnvValue -Name "RCON_PORT"
        if (-not $rconPass) { throw "RCON_PASSWORD missing in .env" }
        if (-not $rconPort) { throw "RCON_PORT missing in .env" }

        Progress "Sending RCON command: $command"
        $result = & $mcrcon -H 127.0.0.1 -P $rconPort -p $rconPass $command 2>&1
        if ($result) { $logBox.AppendText(($result -join "`r`n") + "`r`n") }
        Success "RCON command sent."
    } catch { Fail $_.Exception.Message }
})
$form.Controls.Add($btnTUN)

$btnViewLog = New-Object System.Windows.Forms.Button
$btnViewLog.Location = New-Object System.Drawing.Point(285,65)
$btnViewLog.Size = New-Object System.Drawing.Size(305,40)
$btnViewLog.Text = "View Log (latest.log from VPS)"
$btnViewLog.Add_Click({
    $logBox.Clear()
    try {
        Progress "Downloading latest.log..."
        $path = Get-Remote-Log
        if ($path -and (Test-Path $path)) {
            $logBox.Text = Get-Content $path -Raw
            Success "Log downloaded."
        } else {
            Fail "Failed to download log. Check droplet status and MC_LOG_PATH."
        }
    } catch { Fail $_.Exception.Message }
})
$form.Controls.Add($btnViewLog)

$form.Add_Shown({ $form.Activate() })
[void]$form.ShowDialog()