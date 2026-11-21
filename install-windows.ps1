# MAX BEN PLUS - tai va cai ban Windows moi nhat qua mirror nhanh nhat.
#
# Chay trong PowerShell (Admin). Can curl.exe (co san tu Windows 10 1803).
#   -DryRun   : chi do mirror, tai va kiem SHA-256, khong cai.
#   -NoLaunch : cai xong khong mo app.
#
# Moi mirror chi la duong tai: file luon duoc doi chieu SHA-256 cua release
# tren GitHub (hoac ma bam ghi san ben duoi), nen mirror loi chi lam tai
# that bai, khong the doi noi dung cai dat.
param([switch]$DryRun, [switch]$NoLaunch)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Repo = 'AZZ-vopp/maxben-plus'
# Du phong khi khong goi duoc api.github.com (vd. o Trung Quoc).
$FallbackUrl = 'https://github.com/AZZ-vopp/maxben-plus/releases/download/1.0.12-build76/MAXBEN-PLUS-Windows-1.0.12-build76-setup.exe'
$FallbackSha = '3d0c2dea480fad29b18f50c731dd7cf400e2ecdd565508ce49b47ba5358aa9ff'
# Cung danh sach voi update_mirrors.dart (kUpdateDownloadProxies).
$Proxies = @(
  'https://gh-proxy.org', 'https://v4.gh-proxy.org', 'https://v6.gh-proxy.org',
  'https://cdn.gh-proxy.org', 'https://axisnow.gh-proxy.org', 'https://gh-proxy.com'
)
$AppExe = Join-Path $env:ProgramFiles 'MAXBEN PLUS\MAXBEN-PLUS.exe'

if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) {
  throw 'Khong tim thay curl.exe (can Windows 10 1803 tro len).'
}
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin -and -not $DryRun) { throw 'Hay mo PowerShell bang Run as administrator.' }

# 1. Ban moi nhat: thu GitHub API truc tiep, roi qua tung mirror.
$assetUrl = $null; $sha = $null
$api = "https://api.github.com/repos/$Repo/releases/latest"
foreach ($u in @($api) + ($Proxies | ForEach-Object { "$_/$api" })) {
  try {
    $rel = Invoke-RestMethod -Uri $u -TimeoutSec 6 -UseBasicParsing -Headers @{ 'User-Agent' = 'maxben-installer' }
    $a = $rel.assets | Where-Object { $_.name -like '*Windows*setup.exe' } | Select-Object -First 1
    if ($a -and $a.browser_download_url -like 'https://github.com/*' -and $a.digest -like 'sha256:*') {
      $assetUrl = $a.browser_download_url; $sha = $a.digest.Substring(7).ToLower()
      Write-Host "Ban moi nhat: $($rel.tag_name)"
      break
    }
  } catch { }
}
if (-not $assetUrl) {
  $assetUrl = $FallbackUrl; $sha = $FallbackSha
  Write-Host 'Khong doc duoc GitHub API, dung ban ghi san (build 76).'
}

# 2. Do toc do moi duong tai cung luc: tai thu 512 KB, toi da 8 giay.
$candidates = @($assetUrl) + ($Proxies | ForEach-Object { "$_/$assetUrl" })
$work = Join-Path $env:TEMP ('maxben-probe-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
$procs = @()
for ($i = 0; $i -lt $candidates.Count; $i++) {
  $out = Join-Path $work "$i.txt"
  $cargs = @('-sL', '--proto', '=https', '--proto-redir', '=https', '-r', '0-524287',
            '-o', 'NUL', '--max-time', '8', '-w', '%{http_code},%{size_download},%{speed_download}',
            $candidates[$i])
  $procs += Start-Process curl.exe -ArgumentList $cargs -NoNewWindow -PassThru -RedirectStandardOutput $out
}
$procs | Wait-Process -Timeout 15 -ErrorAction SilentlyContinue
$procs | Where-Object { -not $_.HasExited } | Stop-Process -Force -ErrorAction SilentlyContinue

$results = for ($i = 0; $i -lt $candidates.Count; $i++) {
  $host_ = ([Uri]$candidates[$i]).Host
  $speed = 0
  $f = Join-Path $work "$i.txt"
  if (Test-Path $f) {
    $p = ((Get-Content $f -Raw) -as [string]).Trim() -split ','
    if ($p.Count -ge 3 -and ($p[0] -eq '200' -or $p[0] -eq '206') -and [double]$p[1] -ge 65536) {
      $speed = [double]$p[2]
    }
  }
  [pscustomobject]@{ Host = $host_; KBps = [math]::Round($speed / 1024); Url = $candidates[$i] }
}
Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
$results | Sort-Object KBps -Descending | Format-Table Host, KBps -AutoSize | Out-Host

$ordered = @($results | Where-Object { $_.KBps -gt 0 } | Sort-Object KBps -Descending)
if ($ordered.Count -eq 0) { throw 'Khong duong tai nao tra loi. Kiem tra mang roi chay lai.' }

# 3. Tai tu duong nhanh nhat; loi hoac sai SHA thi chuyen duong ke tiep.
$file = Join-Path $env:TEMP 'MAXBEN-PLUS-setup.exe'
$ok = $false
foreach ($r in $ordered) {
  Write-Host "Dang tai qua $($r.Host) ..."
  Remove-Item $file -Force -ErrorAction SilentlyContinue
  & curl.exe -L --fail --proto '=https' --proto-redir '=https' --retry 2 --connect-timeout 10 -o $file $r.Url
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $file)) { Write-Host '  Tai loi, thu duong khac.'; continue }
  $got = (Get-FileHash $file -Algorithm SHA256).Hash.ToLower()
  if ($got -ne $sha) { Write-Host '  Sai SHA-256, bo file nay.'; continue }
  $ok = $true; break
}
if (-not $ok) { Remove-Item $file -Force -ErrorAction SilentlyContinue; throw 'Khong tai duoc file dung tu duong nao.' }
Write-Host 'Da tai va kiem SHA-256: dung.'

if ($DryRun) { Write-Host "DryRun: khong cai. File: $file"; return }

# 4. Cai im lang (bo cai tu tat app, loi va helper), roi mo app.
Write-Host 'Dang cai ...'
$p = Start-Process $file -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -Wait -PassThru
Remove-Item $file -Force -ErrorAction SilentlyContinue
if ($p.ExitCode -ne 0) { throw "Bo cai bao loi (ma $($p.ExitCode))." }
if (Test-Path $AppExe) {
  Write-Host ('Da cai ban ' + (Get-Item $AppExe).VersionInfo.FileVersion)
  if (-not $NoLaunch) { Start-Process $AppExe }
} else {
  Write-Host 'Cai xong nhung khong thay MAXBEN-PLUS.exe o thu muc mac dinh.'
}
