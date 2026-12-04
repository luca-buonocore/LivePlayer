# Builds the standalone server for the Windows installer:
#   server\dist\liveplayer-server\liveplayer-server.exe (+ deno.exe)
# Run from the server folder:  powershell -File build_server.ps1
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

.\.venv\Scripts\python.exe -m pip install --quiet --upgrade "yt-dlp[default]" pyinstaller
.\.venv\Scripts\python.exe -m PyInstaller --noconfirm --clean --noconsole `
  --name liveplayer-server `
  --collect-all yt_dlp --collect-all yt_dlp_ejs --collect-all imageio_ffmpeg `
  --collect-submodules uvicorn --collect-submodules liveplayer_server `
  launcher.py

# The real deno.exe (WinGet puts only a link on the PATH).
$deno = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Recurse -Filter deno.exe -ErrorAction SilentlyContinue |
  Select-Object -First 1 -ExpandProperty FullName
if (-not $deno) { $deno = (Get-Command deno -ErrorAction Stop).Source }
Copy-Item $deno dist\liveplayer-server\deno.exe -Force
Write-Output "Built dist\liveplayer-server"
