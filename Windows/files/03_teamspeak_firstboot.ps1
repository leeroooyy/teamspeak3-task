$ErrorActionPreference = 'Stop'

$initDir  = 'C:\ProgramData\TeamSpeak3-init'
$credsDir = 'C:\ProgramData\TeamSpeak_creds'
$creds    = "$credsDir\credentials.txt"
$firstLog = "$credsDir\first_start.log"
$tsDir    = 'C:\TeamSpeak3'
$taskName = 'TeamSpeak3-FirstBoot'

Start-Transcript -Path (Join-Path $initDir 'firstboot.log') -Append | Out-Null
try {
    if (Test-Path $creds) {
        Write-Output 'Credentials already exist, nothing to do'
        return
    }
    New-Item -Path $credsDir -ItemType Directory -Force | Out-Null
    icacls $credsDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null

    $chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'.ToCharArray()
    $rng   = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $len   = Get-Random -Minimum 12 -Maximum 18
    $bytes = New-Object byte[] $len
    $rng.GetBytes($bytes)
    $queryPass = -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })

    Remove-Item -Path "$tsDir\ts3server.sqlitedb*", "$tsDir\logs", "$tsDir\files" -Recurse -Force -ErrorAction SilentlyContinue

    $proc = Start-Process -FilePath "$tsDir\ts3server.exe" -WorkingDirectory $tsDir -PassThru -NoNewWindow `
                -ArgumentList 'license_accepted=1', "serveradmin_password=$queryPass" `
                -RedirectStandardOutput "$credsDir\first_start.out" -RedirectStandardError "$credsDir\first_start.err"

    $token = $null
    for ($i = 1; $i -le 60; $i++) {
        Start-Sleep -Seconds 2
        if (Test-Path "$tsDir\logs") {
            $m = Select-String -Path "$tsDir\logs\*.log" -Pattern 'token=([A-Za-z0-9+/=]+)' | Select-Object -Last 1
            if ($m) { $token = $m.Matches[0].Groups[1].Value; break }
        }
        if ($proc.HasExited) { throw 'TeamSpeak server exited during first start' }
    }
    if (-not $token) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue; throw 'TeamSpeak privilege key not found in log' }
    Start-Sleep -Seconds 3

    $apiKey = ''
    try {
        $client = New-Object System.Net.Sockets.TcpClient('127.0.0.1', 10011)
        $stream = $client.GetStream()
        $writer = New-Object System.IO.StreamWriter($stream)
        $writer.NewLine = "`n"
        $buf    = New-Object byte[] 4096
        $answer = ''

        $writer.WriteLine("login serveradmin $queryPass")
        $writer.WriteLine('apikeyadd scope=manage lifetime=0')
        $writer.Flush()

        $deadline = (Get-Date).AddSeconds(15)
        while ((Get-Date) -lt $deadline -and ([regex]::Matches($answer, 'error id=')).Count -lt 2) {
            if ($stream.DataAvailable) {
                $n = $stream.Read($buf, 0, $buf.Length)
                if ($n -le 0) { break }
                $answer += [System.Text.Encoding]::UTF8.GetString($buf, 0, $n)
            }
            else { Start-Sleep -Milliseconds 200 }
        }
        ($answer -split "`n") | Where-Object { $_ -match '^error' } | ForEach-Object { Write-Output "ServerQuery: $($_.Trim())" }

        $k = [regex]::Match($answer, 'apikey=(\S+)')
        if ($k.Success) { $apiKey = $k.Groups[1].Value.Replace('\/', '/').Replace('\\', '\') }

        $writer.WriteLine('serverprocessstop')
        $writer.Flush()
        Start-Sleep -Seconds 2
        $client.Close()
    }
    catch { Write-Output "ServerQuery failed: $($_.Exception.Message)" }
    if ($proc.WaitForExit(30000)) { Write-Output 'First start stopped cleanly' }
    else { Write-Output 'First start did not stop, killing'; Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }

    Get-Content -Path "$tsDir\logs\*.log" -ErrorAction SilentlyContinue | Set-Content -Path $firstLog -Encoding UTF8

    $action    = New-ScheduledTaskAction -Execute "$tsDir\ts3server.exe" -Argument 'license_accepted=1' -WorkingDirectory $tsDir
    $trigger   = New-ScheduledTaskTrigger -AtStartup
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings  = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 `
                     -RestartInterval (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName 'TeamSpeak3Server' -Action $action -Trigger $trigger `
        -Principal $principal -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName 'TeamSpeak3Server'

    $publicIp = '<public-ip>'
    try {
        $imds     = Invoke-RestMethod -Method PUT -Uri 'http://169.254.169.254/latest/api/token' -Headers @{ 'X-aws-ec2-metadata-token-ttl-seconds' = '60' } -TimeoutSec 5
        $publicIp = Invoke-RestMethod -Uri 'http://169.254.169.254/latest/meta-data/public-ipv4' -Headers @{ 'X-aws-ec2-metadata-token' = $imds } -TimeoutSec 5
    }
    catch { Write-Output "No public IP: $($_.Exception.Message)" }

    @(
        '# TeamSpeak 3 - credentials of this VM (generated on first start)'
        "SERVER_ADDRESS=${publicIp}:9987"
        'VOICE_PORT=9987/udp'
        'FILETRANSFER_PORT=30033/tcp'
        'QUERY_PORT=10011/tcp'
        'SERVERADMIN_LOGIN=serveradmin'
        "SERVERADMIN_PASSWORD=$queryPass"
        "API_KEY=$apiKey"
        "PRIVILEGE_KEY=$token"
    ) | Set-Content -Path $creds -Encoding UTF8

    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    Write-Output 'TeamSpeak credentials generated'
}
catch {
    Write-Output "ERROR: $($_.Exception.Message)"
    throw
}
finally {
    Stop-Transcript | Out-Null
}
