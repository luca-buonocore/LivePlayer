# Smoke test against a RUNNING server.
# Usage:  .\scripts\smoke_test.ps1 -BaseUrl http://localhost:8787 -ApiKey <key>
param(
    [string]$BaseUrl = "http://localhost:8787",
    [Parameter(Mandatory = $true)][string]$ApiKey,
    [string]$VideoId = "jNQXAC9IVRw"
)
$ErrorActionPreference = "Stop"
$headers = @{ "X-Api-Key" = $ApiKey }

Write-Host "== /health"
Invoke-RestMethod "$BaseUrl/health" | Format-List

Write-Host "== /search?q=me at the zoo&limit=3"
Invoke-RestMethod "$BaseUrl/search?q=me%20at%20the%20zoo&limit=3" -Headers $headers |
    Format-Table videoId, durationSec, channel, title -AutoSize

Write-Host "== /info/$VideoId"
Invoke-RestMethod "$BaseUrl/info/$VideoId" -Headers $headers | Format-List

Write-Host "== /download/$VideoId"
$out = Join-Path $env:TEMP "lp_smoke_$VideoId.m4a"
$r = Invoke-WebRequest "$BaseUrl/download/$VideoId" -Headers $headers -OutFile $out -PassThru -UseBasicParsing
Write-Host ("Content-Type:   " + $r.Headers["Content-Type"])
Write-Host ("Content-Length: " + $r.Headers["Content-Length"])
Write-Host ("Title:          " + [uri]::UnescapeDataString($r.Headers["X-LP-Title"]))
Write-Host ("Artist:         " + [uri]::UnescapeDataString($r.Headers["X-LP-Artist"]))
Write-Host ("Saved to:       $out ({0} bytes)" -f (Get-Item $out).Length)
Write-Host "OK"
