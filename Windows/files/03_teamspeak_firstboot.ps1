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

    Remove-Item -Path "$tsDir\ts3server.sqlitedb*", "$tsDir\logs", "$tsDir\files" -Recurse -Force -ErrorAction SilentlyContinue

    $proc = Start-Process -FilePath "$tsDir\ts3server.exe" -WorkingDirectory $tsDir -PassThru -NoNewWindow `
                -ArgumentList 'license_accepted=1' `
                -RedirectStandardOutput $firstLog -RedirectStandardError "$credsDir\first_start.err"

    $ready = $false
    for ($i = 1; $i -le 60; $i++) {
        Start-Sleep -Seconds 2
        $files = @($firstLog) + @(Get-ChildItem -Path "$tsDir\logs\*.log" -ErrorAction SilentlyContinue | ForEach-Object FullName)
        if (Select-String -Path $files -Pattern 'token=' -Quiet -ErrorAction SilentlyContinue) { $ready = $true; break }
        if ($proc.HasExited) { throw 'TeamSpeak server exited during first start' }
    }
    if (-not $ready) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue; throw 'TeamSpeak privilege key not found' }
    Start-Sleep -Seconds 3

    $text       = (@(Get-Content -Path $firstLog) + @(Get-Content -Path "$tsDir\logs\*.log")) -join "`n"
    $queryLogin = ([regex]::Matches($text, 'loginname= *"([^"]+)"')   | Select-Object -Last 1).Groups[1].Value
    $queryPass  = ([regex]::Matches($text, 'password= *"([^"]+)"')    | Select-Object -Last 1).Groups[1].Value
    $apiKey     = ([regex]::Matches($text, 'apikey= *"([^"]+)"')      | Select-Object -Last 1).Groups[1].Value
    $token      = ([regex]::Matches($text, 'token=([A-Za-z0-9+/=]+)') | Select-Object -Last 1).Groups[1].Value
    if (-not $queryLogin) { $queryLogin = 'serveradmin' }
    if (-not $queryPass -or -not $token) {
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        throw "Cannot parse TeamSpeak credentials from $firstLog"
    }

    try {
        $client = New-Object System.Net.Sockets.TcpClient('127.0.0.1', 10011)
        $writer = New-Object System.IO.StreamWriter($client.GetStream())
        $writer.NewLine = "`n"
        $qPass  = $queryPass.Replace('\', '\\').Replace('/', '\/').Replace(' ', '\s').Replace('|', '\p')
        $writer.WriteLine("login $queryLogin $qPass")
        $writer.WriteLine('serverprocessstop')
        $writer.Flush()
        Start-Sleep -Seconds 2
        $client.Close()
    }
    catch { Write-Output "ServerQuery stop failed: $($_.Exception.Message)" }
    if (-not $proc.WaitForExit(30000)) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }

    Get-Content -Path "$tsDir\logs\*.log" -ErrorAction SilentlyContinue | Add-Content -Path $firstLog

    $action    = New-ScheduledTaskAction -Execute "$tsDir\ts3server.exe" -Argument 'license_accepted=1' -WorkingDirectory $tsDir
    $trigger   = New-ScheduledTaskTrigger -AtStartup
    $principal = New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\NETWORK SERVICE' -LogonType ServiceAccount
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
        '# TeamSpeak 3 - креди цієї ВМ (згенеровані сервером при першому запуску)'
        "SERVER_ADDRESS=${publicIp}:9987"
        'VOICE_PORT=9987/udp'
        'FILETRANSFER_PORT=30033/tcp'
        'QUERY_PORT=10011/tcp'
        "SERVERADMIN_LOGIN=$queryLogin"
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
