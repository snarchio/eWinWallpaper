## Scarica l'immagine del giorno da Bing e la imposta come sfondo
#$url = "https://www.bing.com/HPImageArchive.aspx?format=js&idx=0&n=1&mkt=it-IT"
#$json = Invoke-RestMethod -Uri $url
#$imageUrl = "https://www.bing.com" + $json.images[0].url
#$dest = "$env:USERPROFILE\Wallpaper\BingWallpaper.jpg"

## Wikipedia Picture of the Day
#$date = Get-Date -Format "yyyy/MM/dd"
#$apiUrl = "https://en.wikipedia.org/api/rest_v1/feed/featured/$date"
#$response = Invoke-RestMethod -Uri $apiUrl -Headers @{"User-Agent" = "WallpaperScript/1.0"}
#$imageUrl = $response.image.image.source
#$dest = "$env:USERPROFILE\Wallpaper\BingWallpaper.jpg"

# Any error aborts the run, is written to the log and shown in a popup
$ErrorActionPreference = "Stop"

# Show the failure in a popup that offers to open the log. It runs in its own process so it
# stays open after this script exits (the scheduled task is stopped after 1 hour). Windows
# notifications are not used because they don't appear when turned off in Settings.
function Show-FailurePopup([System.Management.Automation.ErrorRecord]$failure, [string]$log) {
    $status = 0
    if ($failure.Exception.Response) { $status = [int]$failure.Exception.Response.StatusCode }
    $reason = if ($status -in 403, 429) {
        "Wikimedia blocked or rate-limited the request (error $status)."
    } else {
        $failure.Exception.Message
    }
    $text = "The wallpaper was not updated.`n`n$reason`n`nOpen the log?"
    $quote = { param($value) "'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($value) + "'" }
    # 4148 = Yes/No buttons (4) + warning icon (48) + always on top (4096); 6 = Yes
    $command = "if ((New-Object -ComObject WScript.Shell).Popup($(& $quote $text), 0, 'Wallpaper script failed', 4148) -eq 6) { notepad.exe $(& $quote $log) }"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -EncodedCommand $encoded"
}

trap {
    $failure = $_
    Write-Host "ERROR: $($failure | Out-String)"
    Write-Host $failure.ScriptStackTrace
    try { Show-FailurePopup $failure $logFile } catch { Write-Host "Could not show the popup: $_" }
    try { Stop-Transcript | Out-Null } catch { }
    exit 1
}

# Log each run to its own file in .\logs, keeping only the most recent $maxLogs runs
$logDir  = Join-Path $PSScriptRoot "logs"
$maxLogs = 10
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
Get-ChildItem -Path $logDir -Filter "wallpaper_*.log" |
    Sort-Object Name -Descending |
    Select-Object -Skip ($maxLogs - 1) |
    Remove-Item -Force
$logFile = Join-Path $logDir "wallpaper_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
Start-Transcript -Path $logFile | Out-Null

# Fetch a random featured picture from Wikimedia Commons
# Wikimedia blocks scripts that pose as a browser, so identify this one honestly:
# https://foundation.wikimedia.org/wiki/Policy:Wikimedia_Foundation_User-Agent_Policy
$headers = @{
    "User-Agent" = "WallpaperScript/1.0"
}

# Detect the current primary screen resolution (physical pixels, ignores DPI scaling)
$video = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
    Where-Object { $_.CurrentHorizontalResolution } |
    Select-Object -First 1
if ($video) {
    $screenWidth  = [int]$video.CurrentHorizontalResolution
    $screenHeight = [int]$video.CurrentVerticalResolution
} else {
    Add-Type -AssemblyName System.Windows.Forms
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $screenWidth  = $bounds.Width
    $screenHeight = $bounds.Height
}
$targetAspect = $screenWidth / $screenHeight
$minLandscapeAspect = [Math]::Round($targetAspect * 0.6, 2)
$previewCount = 20
$gcmLimit = 200

Write-Host "Primary screen: ${screenWidth} x ${screenHeight} (aspect $([Math]::Round($targetAspect,3)), minLandscapeAspect $minLandscapeAspect)"

$baseApiUrl = "https://commons.wikimedia.org/w/api.php?action=query&generator=categorymembers&gcmtitle=Category:Featured_pictures_on_Wikimedia_Commons&gcmtype=file&gcmlimit=$gcmLimit&gcmsort=timestamp&gcmdir=desc&prop=imageinfo&iiprop=url|mime|size&iiurlwidth=$screenWidth&format=json&origin=*"
$pagesById = @{}
$continue  = @{}
do {
    $uri = $baseApiUrl
    foreach ($k in $continue.Keys) {
        $uri += "&$k=$([uri]::EscapeDataString([string]$continue[$k]))"
    }
    $response = Invoke-RestMethod -Uri $uri -Headers $headers -TimeoutSec 60
    foreach ($p in $response.query.pages.PSObject.Properties.Value) {
        if (-not $pagesById.ContainsKey($p.pageid)) {
            $pagesById[$p.pageid] = $p
        } elseif ($p.imageinfo -and -not $pagesById[$p.pageid].imageinfo) {
            $pagesById[$p.pageid] | Add-Member -NotePropertyName imageinfo -NotePropertyValue $p.imageinfo -Force
        }
    }
    $continue = @{}
    if ($response.continue) {
        # Skip gcmcontinue — we only want to resolve imageinfo for already-generated pages,
        # not page through the entire category.
        $response.continue.PSObject.Properties | Where-Object { $_.Name -ne 'gcmcontinue' } |
            ForEach-Object { $continue[$_.Name] = $_.Value }
        if ($continue.ContainsKey('continue')) {
            # The 'continue' meta-param encodes "generatormodule||propmodule"; drop the generator part.
            $propPart = ($continue['continue'] -split '\|\|', 2)[-1]
            if ($propPart) { $continue['continue'] = "||$propPart" }
            else { $continue.Remove('continue') }
        }
    }
} while ($continue.Count -gt 0)
$allPages = @($pagesById.Values)

# Keep only landscape JPEG/PNG images that are not too square.
$pages = $allPages | Where-Object {
    $_.imageinfo -and
    $_.imageinfo[0].mime -match "image/(jpeg|png)" -and
    $_.imageinfo[0].url -and
    $_.imageinfo[0].width -and
    $_.imageinfo[0].height -and
    $_.imageinfo[0].width -gt $_.imageinfo[0].height -and
    (($_.imageinfo[0].width / $_.imageinfo[0].height) -ge $minLandscapeAspect)
}
if (-not $pages) {
    Write-Error "No suitable landscape images found."
    exit 1
}

# Score each image by aspect ratio distance from the monitor and pick from the best few.
$rankedPages = $pages | ForEach-Object {
    $info = $_.imageinfo[0]
    $aspect = $info.width / $info.height
    [PSCustomObject]@{
        Page       = $_
        AspectDiff = [Math]::Abs($aspect - $targetAspect)
    }
} | Sort-Object AspectDiff

Write-Host "Total candidates: $($allPages.Count)"
Write-Host "Filtered candidates: $($pages.Count)"

$displayCount = [Math]::Min($previewCount, $rankedPages.Count)
Write-Host "Top $displayCount candidates (closest aspect ratio first):"
$previewRows = $rankedPages | Select-Object -First $displayCount | ForEach-Object -Begin { $rank = 1 } -Process {
    $info = $_.Page.imageinfo[0]
    $aspect = $info.width / $info.height
    [PSCustomObject]@{
        Rank   = $rank
        Width  = $info.width
        Height = $info.height
        Aspect = [Math]::Round($aspect, 3)
        Diff   = [Math]::Round($_.AspectDiff, 3)
        Name   = $_.Page.title
    }
    $rank++
}
$previewRows | Format-Table -AutoSize | Out-String | Write-Host

$selected = $rankedPages[0..($displayCount - 1)] | Get-Random
$bestPage = $selected.Page

# Prefer the screen-sized thumbnail: Wikimedia rate-limits scripts that download originals.
$imageUrl   = if ($bestPage.imageinfo[0].thumburl) { $bestPage.imageinfo[0].thumburl } else { $bestPage.imageinfo[0].url }
$imageTitle = $bestPage.title
$imageWidth = $bestPage.imageinfo[0].width
$imageHeight = $bestPage.imageinfo[0].height
Write-Host "Setting wallpaper: $imageTitle ($imageWidth x $imageHeight)"

$ext  = if ($bestPage.imageinfo[0].mime -eq "image/png") { "png" } else { "jpg" }
$download = "$env:USERPROFILE\Wallpaper\CommonsWallpaper_original.$ext"
$dest = "$env:USERPROFILE\Wallpaper\CommonsWallpaper.jpg"

# salva l'immagine
Write-Host "Downloading: $imageUrl"
# exit 0
Invoke-WebRequest -Uri $imageUrl -OutFile $download -Headers $headers -TimeoutSec 60

# Scale the image down to just cover the screen. Windows silently renders a black
# wallpaper for very large sources (e.g. 9652x3640) even though SystemParametersInfo succeeds.
Add-Type -AssemblyName System.Drawing
$src = [System.Drawing.Image]::FromFile($download)
try {
    $scale = [Math]::Min(1.0, [Math]::Max($screenWidth / $src.Width, $screenHeight / $src.Height))
    $outWidth  = [int][Math]::Ceiling($src.Width * $scale)
    $outHeight = [int][Math]::Ceiling($src.Height * $scale)
    $bmp = New-Object System.Drawing.Bitmap $outWidth, $outHeight
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.DrawImage($src, 0, 0, $outWidth, $outHeight)
        $g.Dispose()
        $jpegCodec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq "image/jpeg" }
        $encoderParams = New-Object System.Drawing.Imaging.EncoderParameters 1
        $encoderParams.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter ([System.Drawing.Imaging.Encoder]::Quality), 95L
        $bmp.Save($dest, $jpegCodec, $encoderParams)
    } finally {
        $bmp.Dispose()
    }
} finally {
    $src.Dispose()
}
Remove-Item $download -Force
Write-Host "Resized to: $outWidth x $outHeight"

# setta il wallpaper
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class Wallpaper {
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  public static extern int SystemParametersInfo(int uAction, int uParam, string lpvParam, int fuWinIni);
}
"@
$transcoded = "$env:APPDATA\Microsoft\Windows\Themes\TranscodedWallpaper"
$setStart = Get-Date
$result = [Wallpaper]::SystemParametersInfo(20, 0, $dest, 3)
if ($result -eq 0) {
    throw "SystemParametersInfo failed to set wallpaper to $dest"
}
# A nonzero result doesn't guarantee Windows could render the image; it rewrites
# TranscodedWallpaper only when it actually applied the new wallpaper.
if (-not (Test-Path $transcoded) -or (Get-Item $transcoded).LastWriteTime -lt $setStart.AddSeconds(-1)) {
    throw "Windows accepted $dest but did not apply it (TranscodedWallpaper not updated)"
}
Write-Host "Wallpaper set successfully."
Stop-Transcript | Out-Null