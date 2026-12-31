# One step to a Luarmor release: compile check -> bundle -> opens dist\ZenoHub.luarmor.lua. Then upload that file to the Luarmor script by hand.
#   powershell -File tools/release.ps1
# The two values below are public (the key page and the loader link), no secrets. Add a game: new script in the same Luarmor project, new build line.
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root
$keyLink = 'https://ads.luarmor.net/get_key?for=Free_Key_Lootlabs-WEMIAVnInAFs'
# No double quotes in this line: Windows PowerShell drops them on the way to python. Five tries, one network blip must not cost the hub.
$url = 'https://api.luarmor.net/files/v4/loaders/f7c8e9e8479f09da274d06d9ecbfc33e.lua'
$boot = "for i = 1, 5 do local ok, s = pcall(game.HttpGet, game, '$url') local f = ok and loadstring(s) if f then f() break end task.wait(i) end"

lune run tools/check
if ($LASTEXITCODE -ne 0) { Write-Error "Compile check failed, nothing built."; exit 1 }
foreach ($t in Get-ChildItem tools\regression\*_test.luau) {
    lune run ("tools/regression/" + $t.BaseName)
    if ($LASTEXITCODE -ne 0) { Write-Error "$($t.Name) failed, nothing built."; exit 1 }
}
python tools/build_bundle.py --key-link $keyLink --boot $boot
if ($LASTEXITCODE -ne 0) { Write-Error "Build failed."; exit 1 }
$out = Join-Path $root "dist\ZenoHub.luarmor.lua"
lune run tools/check dist/ZenoHub.luarmor.lua dist/boot_test.lua
if ($LASTEXITCODE -ne 0) { Write-Error "The finished bundle does not compile, do not upload it."; exit 1 }
explorer.exe /select,$out
Write-Output "Done. Upload $out to the Luarmor script 'Anime Adventures' (Heartbeat on, the rest off)."
