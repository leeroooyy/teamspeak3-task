$ErrorActionPreference = 'Stop'

$work    = 'C:\teamspeak-build'
$tsDir   = 'C:\TeamSpeak3'
$testDir = "$work\verify"
$build   = Get-Content -Path "$work\build.json" -Raw | ConvertFrom-Json

if (Test-Path $testDir) { Remove-Item -Path $testDir -Recurse -Force }
Copy-Item -Path $tsDir -Destination $testDir -Recurse

$proc = Start-Process -FilePath "$testDir\ts3server.exe" -WorkingDirectory $testDir -PassThru -NoNewWindow `
            -ArgumentList 'license_accepted=1' `
            -RedirectStandardOutput "$work\verify.out" -RedirectStandardError "$work\verify.err"

$ready = $false
for ($i = 1; $i -le 60; $i++) {
    Start-Sleep -Seconds 2
    if ((Test-Path "$testDir\logs") -and (Select-String -Path "$testDir\logs\*.log" -Pattern 'token=' -Quiet)) { $ready = $true; break }
    if ($proc.HasExited) { Write-Host 'Server process exited'; break }
    Write-Host "Waiting for TeamSpeak... ($i/60)"
}
if (-not $ready) {
    if (Test-Path "$testDir\logs") { Get-Content -Path "$testDir\logs\*.log" | Select-Object -Last 20 | Write-Host }
    throw 'TeamSpeak server did not start'
}
Start-Sleep -Seconds 3

$udp = Get-NetUDPEndpoint -LocalPort 9987 -ErrorAction SilentlyContinue
$tcp = Get-NetTCPConnection -State Listen -LocalPort 30033, 10011 -ErrorAction SilentlyContinue
$udp | Format-Table LocalAddress, LocalPort -AutoSize | Out-String | Write-Host
$tcp | Format-Table LocalAddress, LocalPort, State -AutoSize | Out-String | Write-Host
if (-not $udp) { throw 'UDP 9987 is not listening' }
if (@($tcp | Where-Object LocalPort -eq 30033).Count -eq 0) { throw 'TCP 30033 is not listening' }
if (@($tcp | Where-Object LocalPort -eq 10011).Count -eq 0) { throw 'TCP 10011 is not listening' }

# Парсинг кредів з виводу і логу — так само, як у скрипті першого запуску ВМ
$text      = (@(Get-Content -Path "$work\verify.out" -ErrorAction SilentlyContinue) + @(Get-Content -Path "$testDir\logs\*.log")) -join "`n"
$testPass  = ([regex]::Matches($text, 'password= *"([^"]+)"')        | Select-Object -Last 1).Groups[1].Value
$testToken = ([regex]::Matches($text, 'token=([A-Za-z0-9+/=]+)')     | Select-Object -Last 1).Groups[1].Value
if (-not $testPass)  { throw 'serveradmin password not found in log' }
if (-not $testToken) { throw 'privilege key not found in log' }
Write-Host "Parsed from log: serveradmin password ($($testPass.Length) chars), privilege key ($($testToken.Length) chars)"

$client = New-Object System.Net.Sockets.TcpClient('127.0.0.1', 10011)
$client.ReceiveTimeout = 10000
$stream = $client.GetStream()
$writer = New-Object System.IO.StreamWriter($stream)
$writer.NewLine = "`n"
$qPass  = $testPass.Replace('\', '\\').Replace('/', '\/').Replace(' ', '\s').Replace('|', '\p')
$writer.WriteLine("login serveradmin $qPass")
$writer.WriteLine('version')
$writer.WriteLine('quit')
$writer.Flush()
$reader = New-Object System.IO.StreamReader($stream)
try { $answer = $reader.ReadToEnd() } catch { $answer = '' }
$client.Close()
Write-Host $answer
if ($answer -notmatch 'version=') { throw 'ServerQuery: version not returned' }
if (([regex]::Matches($answer, 'error id=0 msg=ok')).Count -lt 2) { throw 'ServerQuery: login failed' }

Stop-Process -Id $proc.Id -Force
$proc.WaitForExit(30000) | Out-Null
Start-Sleep -Seconds 2
Remove-Item -Path $testDir -Recurse -Force
if (Test-Path "$tsDir\ts3server.sqlitedb") { throw 'Database must not be present in the image' }

Write-Host "BUILD_SUMMARY teamspeak=$($build.tsVersion)"
