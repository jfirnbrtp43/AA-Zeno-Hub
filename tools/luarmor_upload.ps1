# Checks the Luarmor account: finds the hub's script and shows its version, sends nothing. The upload itself is done by hand in the dashboard:
# Luarmor refuses the API replace without a Cloudflare Turnstile (human check) token, which a script must not fake (tried 2026-11-23).
#   powershell -File tools/luarmor_upload.ps1
# Needs (never commit either): the account API key in the LUARMOR_API_KEY environment variable (setx LUARMOR_API_KEY <key>, then a new terminal),
# and this PC's public IP whitelisted in the Luarmor dashboard (the API is closed to other addresses).
$ErrorActionPreference = "Stop"
$scriptId = "f7c8e9e8479f09da274d06d9ecbfc33e"   # the id in the Luarmor loader URL (public)
$key = $env:LUARMOR_API_KEY
if (-not $key) { $key = [Environment]::GetEnvironmentVariable("LUARMOR_API_KEY", "User") } # setx only reaches NEW terminals: read the saved value directly
if (-not $key) { Write-Error "LUARMOR_API_KEY is not set. Run: setx LUARMOR_API_KEY <your key>   then open a new terminal." }
$file = Join-Path (Split-Path $PSScriptRoot -Parent) "dist\ZenoHub.luarmor.lua"
if (-not (Test-Path $file)) { Write-Error "Missing $file. Run tools\release.ps1 first." }

# the account details list every project with its scripts
$details = Invoke-RestMethod -Method Get -Uri "https://api.luarmor.net/v3/keys/$key/details" -Headers @{ Authorization = $key }
$project, $script = $null, $null
foreach ($p in @($details.projects)) {
    foreach ($s in @($p.scripts)) { if ($s.script_id -eq $scriptId) { $project, $script = $p, $s } }
}
if (-not $script) { Write-Error "Script $scriptId was not found in this account's projects." }
Write-Output ("Found script '{0}' (version {1}, ffa={2}, silent={3}) in project '{4}'." -f $script.script_name, $script.script_version, $script.ffa, $script.silent, $project.name)
Write-Output ("File: {0} ({1:N0} KB). Upload it in the Luarmor dashboard." -f $file, ((Get-Item $file).Length / 1KB))
