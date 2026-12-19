# eWinWallpaper

A PowerShell script that sets your Windows desktop wallpaper to a random featured picture from [Wikimedia Commons](https://commons.wikimedia.org/wiki/Category:Featured_pictures_on_Wikimedia_Commons), picked to best match your monitor's resolution and aspect ratio.

## What it does

`wallpaper.ps1`:

1. Detects your primary monitor's resolution (via WMI, falling back to `System.Windows.Forms`).
2. Queries the Wikimedia Commons API for recent featured pictures.
3. Filters candidates to landscape JPEG/PNG images with an aspect ratio close to your screen's.
4. Ranks the results by how closely their aspect ratio matches your screen, then picks a random image from the top candidates for variety.
5. Downloads a screen-sized version of the chosen image to `%USERPROFILE%\Wallpaper\CommonsWallpaper_original.<ext>`, scales it down to just cover the screen, and saves it as `CommonsWallpaper.jpg` (the download is then deleted). Windows silently renders a black wallpaper for very large images, so this step is required.
6. Sets it as the desktop wallpaper via the `SystemParametersInfo` Win32 API, then confirms Windows actually applied it.

## Usage

Run manually:

```powershell
powershell.exe -ExecutionPolicy Bypass -File wallpaper.ps1
```

## Logs

Each run writes a full transcript (screen detection, candidate list, chosen image, and any error with its stack trace) to `logs\wallpaper_<yyyyMMdd_HHmmss>.log` next to the script. Only the 10 most recent logs are kept; older ones are deleted at the start of each run (change `$maxLogs` to adjust). A failed run exits with code 1, so Task Scheduler also shows it as failed.

## Failure popup

When a run fails for any reason, a popup stays on screen with the cause (for example, that Wikimedia blocked the request) and offers to open the log. It doesn't depend on Windows notifications being turned on.

The popup comes from the script itself, so it can't report a run that never started, for example because the scheduled task is disabled, the PC is on battery, or the script was moved.

## Troubleshooting

If the wallpaper doesn't change, these show what Windows actually did:

- `HKCU\Control Panel\Desktop\WallPaper`: the path Windows was given.
- `%APPDATA%\Microsoft\Windows\Themes\TranscodedWallpaper`: rewritten only when Windows really applies a new wallpaper. The script fails the run if this file wasn't updated.
- `%APPDATA%\Microsoft\Windows\Themes\CachedFiles\CachedImage_<width>_<height>_POS*.jpg`: the copy rendered for your screen. It's solid black when Windows couldn't render the source image.

If the log shows error 429 from Wikimedia, the request was blocked or rate-limited. Its [robot policy](https://wikitech.wikimedia.org/wiki/Robot_policy) asks scripts to identify themselves in the `User-Agent` header (never pose as a browser) and to prefer thumbnails over original files. Wait a few minutes before retrying.

## Automating with Task Scheduler

`wallpaper_from_bing.xml` is a Windows Task Scheduler task definition that runs `wallpaper.ps1` once a day (with a random delay up to 1 hour after 08:00), so the wallpaper refreshes automatically each day.

Import it with:

```powershell
schtasks /Create /XML wallpaper_from_bing.xml /TN "wallpaper_from_bing"
```

## Requirements

- Windows PowerShell
- Internet access to `commons.wikimedia.org`
