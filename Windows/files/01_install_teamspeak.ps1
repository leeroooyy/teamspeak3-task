$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$work    = 'C:\teamspeak-build'
$tsDir   = 'C:\TeamSpeak3'
$initDir = 'C:\ProgramData\TeamSpeak3-init'
New-Item -Path $work -ItemType Directory -Force | Out-Null

New-Item -Path $initDir -ItemType Directory -Force | Out-Null
icacls $initDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null

Invoke-WebRequest -Uri 'https://aka.ms/vs/17/release/vc_redist.x64.exe' -OutFile "$work\vc_redist.x64.exe" -UseBasicParsing
$p = Start-Process -FilePath "$work\vc_redist.x64.exe" -ArgumentList '/install', '/quiet', '/norestart' -Wait -PassThru
if ($p.ExitCode -notin 0, 1638, 3010) { throw "vc_redist failed with exit code $($p.ExitCode)" }

$api     = Invoke-RestMethod -Uri 'https://www.teamspeak.com/versions/server.json'
$release = $api.windows.x86_64
$url     = ($release.mirrors.PSObject.Properties | Select-Object -First 1).Value
if (-not $url) { throw 'TeamSpeak server for Windows x86_64 not found' }
Write-Host "TeamSpeak $($release.version): $url"

$zip = "$work\teamspeak.zip"
Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
if ((Get-FileHash -Path $zip -Algorithm SHA256).Hash -ne $release.checksum) { throw 'TeamSpeak SHA256 mismatch' }
Write-Host 'TeamSpeak SHA256 checksum OK'

if (Test-Path $tsDir) { Remove-Item -Path $tsDir -Recurse -Force }
Expand-Archive -Path $zip -DestinationPath "$work\ts" -Force
$src   = "$work\ts"
$items = @(Get-ChildItem -Path $src)
if ($items.Count -eq 1 -and $items[0].PSIsContainer) { $src = $items[0].FullName }
Move-Item -Path $src -Destination $tsDir

New-Item -Path "$tsDir\.ts3server_license_accepted" -ItemType File -Force | Out-Null

icacls $tsDir /grant '*S-1-5-20:(OI)(CI)M' | Out-Null

$rules = @(
    @{ Name = 'TeamSpeak Voice 9987';         Protocol = 'UDP'; Port = 9987  }
    @{ Name = 'TeamSpeak FileTransfer 30033'; Protocol = 'TCP'; Port = 30033 }
    @{ Name = 'TeamSpeak Query 10011';        Protocol = 'TCP'; Port = 10011 }
)
foreach ($r in $rules) {
    if (-not (Get-NetFirewallRule -DisplayName $r.Name -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -DisplayName $r.Name -Direction Inbound -Protocol $r.Protocol -LocalPort $r.Port -Action Allow | Out-Null
    }
}
Get-NetFirewallRule -DisplayName 'TeamSpeak*' | Format-Table DisplayName, Enabled, Action -AutoSize | Out-String | Write-Host

Set-Content -Path "$tsDir\VERSION" -Value $release.version -Encoding ASCII
@{ tsVersion = $release.version } | ConvertTo-Json | Set-Content -Path "$work\build.json" -Encoding ASCII
Get-ChildItem -Path $tsDir | Format-Table Name, Length -AutoSize | Out-String | Write-Host
