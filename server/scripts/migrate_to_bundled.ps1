# One-off: moves this PC from the development server (python, server\) to the
# server installed with the app (%LOCALAPPDATA%\LivePlayer\server), keeping
# accounts, synced libraries, the API key and the YouTube account.
$ErrorActionPreference = 'Continue'
$log = Join-Path $PSScriptRoot 'migrate.log'
"start $(Get-Date)" | Out-File $log -Encoding utf8

$server = Split-Path $PSScriptRoot -Parent
$root = Join-Path $env:LOCALAPPDATA 'LivePlayer\server'
New-Item -ItemType Directory -Force $root | Out-Null

# Stop the development server (python listening on 8787).
$listening = Get-NetTCPConnection -LocalPort 8787 -State Listen -ErrorAction SilentlyContinue
foreach ($c in $listening) {
  $p = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
  if ($p -and $p.ProcessName -like 'python*') {
    Stop-Process -Id $p.Id -Force
    "stopped python $($p.Id)" | Out-File $log -Append -Encoding utf8
  }
}
Start-Sleep -Seconds 2

robocopy (Join-Path $server 'data') (Join-Path $root 'data') /E /NFL /NDL /NJH /NJS | Out-Null
"data copied: $((Get-ChildItem (Join-Path $root 'data') -Recurse -File).Count) files" | Out-File $log -Append -Encoding utf8
foreach ($f in 'youtube_cookies.txt', '.env') {
  $src = Join-Path $server $f
  if (Test-Path $src) {
    Copy-Item $src (Join-Path $root $f) -Force
    "copied $f" | Out-File $log -Append -Encoding utf8
  }
}

# Run the packaged server until the app (installed) takes over.
$exe = Join-Path $server 'dist\liveplayer-server\liveplayer-server.exe'
Start-Process $exe -WorkingDirectory (Split-Path $exe)
"started $exe" | Out-File $log -Append -Encoding utf8
