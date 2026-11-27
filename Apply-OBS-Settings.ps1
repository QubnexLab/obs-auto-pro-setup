[CmdletBinding()]
param(
    [ValidateSet('Auto', 'QSV', 'NVENC', 'X264')]
    [string]$Encoder = 'Auto',

    [ValidateRange(1, 240)]
    [int]$Fps = 40,

    [ValidateRange(640, 3840)]
    [int]$StreamWidth = 1280,

    [ValidateRange(360, 2160)]
    [int]$StreamHeight = 720,

    [ValidateRange(500, 20000)]
    [int]$StreamBitrate = 3000,

    [ValidateRange(640, 3840)]
    [int]$RecordWidth = 1920,

    [ValidateRange(360, 2160)]
    [int]$RecordHeight = 1080,

    [ValidateRange(1, 51)]
    [int]$Quality = 12,

    [switch]$NoClose,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

function Write-Step {
    param([string]$Message)
    Write-Host "[OBS Auto Pro] $Message" -ForegroundColor Cyan
}

function Get-IniMap {
    param([Parameter(Mandatory)][string]$Path)

    $map = [ordered]@{}
    $section = ''

    foreach ($line in (Get-Content -LiteralPath $Path -ErrorAction Stop)) {
        if ($line -match '^\s*\[(.+?)\]\s*$') {
            $section = $matches[1].Trim()
            if (-not $map.Contains($section)) {
                $map[$section] = [ordered]@{}
            }
            continue
        }

        if ($section -and $line -match '^\s*([^=;][^=]*?)\s*=\s*(.*?)\s*$') {
            $key = $matches[1].Trim()
            $map[$section][$key] = $matches[2]
        }
    }

    return $map
}

function Get-IniValue {
    param(
        [Parameter(Mandatory)]$Map,
        [Parameter(Mandatory)][string]$Section,
        [Parameter(Mandatory)][string]$Key,
        [string]$Default = ''
    )

    if ($Map.Contains($Section) -and $Map[$Section].Contains($Key)) {
        return [string]$Map[$Section][$Key]
    }
    return $Default
}

function Set-IniValue {
    param(
        [Parameter(Mandatory)]$Map,
        [Parameter(Mandatory)][string]$Section,
        [Parameter(Mandatory)][string]$Key,
        [string]$Value
    )

    if (-not $Map.Contains($Section)) {
        $Map[$Section] = [ordered]@{}
    }
    $Map[$Section][$Key] = [string]$Value
}

function Write-IniMap {
    param(
        [Parameter(Mandatory)]$Map,
        [Parameter(Mandatory)][string]$Path
    )

    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($section in $Map.Keys) {
        $lines.Add("[$section]")
        foreach ($key in $Map[$section].Keys) {
            $lines.Add("$key=$($Map[$section][$key])")
        }
        $lines.Add('')
    }

    [System.IO.File]::WriteAllText(
        $Path,
        (($lines -join "`r`n") + "`r`n"),
        [System.Text.UTF8Encoding]::new($false)
    )
}

function Write-JsonFile {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)]$Object
    )

    $json = $Object | ConvertTo-Json -Depth 6
    [System.IO.File]::WriteAllText(
        $Path,
        $json,
        [System.Text.UTF8Encoding]::new($false)
    )
}

function Escape-ObsPath {
    param([Parameter(Mandatory)][string]$Path)
    return $Path.Replace('\', '\\')
}

Write-Step 'Starting OBS Auto Pro setup'

$configRoot = Join-Path $env:APPDATA 'obs-studio'
if (-not (Test-Path -LiteralPath $configRoot)) {
    throw "OBS config not found: $configRoot. Launch OBS once, then run this script."
}

$globalIni = Join-Path $configRoot 'global.ini'
if (-not (Test-Path -LiteralPath $globalIni)) {
    throw "global.ini not found in $configRoot"
}

$globalMap = Get-IniMap -Path $globalIni
$profileName = Get-IniValue -Map $globalMap -Section 'Basic' -Key 'Profile' -Default 'Untitled'
if ([string]::IsNullOrWhiteSpace($profileName)) {
    $profileName = 'Untitled'
}

$profilesRoot = Join-Path $configRoot 'basic\profiles'
$profileDir = Join-Path $profilesRoot $profileName
if (-not (Test-Path -LiteralPath $profileDir)) {
    $firstProfile = Get-ChildItem -LiteralPath $profilesRoot -Directory -ErrorAction SilentlyContinue |
        Sort-Object Name | Select-Object -First 1
    if ($firstProfile) {
        $profileDir = $firstProfile.FullName
        $profileName = $firstProfile.Name
    }
    else {
        New-Item -ItemType Directory -Path $profileDir -Force | Out-Null
    }
}

$basicIni = Join-Path $profileDir 'basic.ini'
if (-not (Test-Path -LiteralPath $basicIni)) {
    throw "basic.ini not found in $profileDir"
}

# Locate OBS for plugin detection and optional relaunch.
$obsExe = $null
$obsWasRunning = $false
try {
    $proc = Get-Process obs64 -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($proc) {
        $obsWasRunning = $true
        $obsExe = $proc.Path
    }
}
catch {
    # Ignore access-denied on Path.
}

if (-not $obsExe) {
    try {
        $uninstall = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\OBS Studio' -ErrorAction SilentlyContinue
        if ($uninstall -and $uninstall.DisplayIcon) {
            $obsExe = ($uninstall.DisplayIcon -replace '"', '').Trim()
        }
    }
    catch {
        # Ignore registry errors.
    }
}

if (-not $obsExe) {
    foreach ($candidate in @(
        (Join-Path $env:ProgramFiles 'obs-studio\bin\64bit\obs64.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'obs-studio\bin\64bit\obs64.exe')
    )) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
            $obsExe = $candidate
            break
        }
    }
}

$obsRoot = ''
if ($obsExe) {
    # obs64.exe lives in <OBS root>\bin\64bit
    $obsRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $obsExe))
}

function Test-ObsEncoderDll {
    param(
        [string]$Root,
        [Parameter(Mandatory)][string]$DllName
    )

    if (-not $Root) {
        return $true
    }

    $candidates = @(
        (Join-Path $Root "core\$($DllName.Substring(0, $DllName.LastIndexOf('.')))\\$DllName"),
        (Join-Path $Root "obs-plugins\64bit\\$DllName")
    )

    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
            return $true
        }
    }

    $found = Get-ChildItem -LiteralPath $Root -Recurse -Filter $DllName -ErrorAction SilentlyContinue |
        Select-Object -First 1
    return [bool]$found
}

# Auto encoder detection.
$gpus = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
$isIntel = [bool]($gpus -match 'Intel')
$isNvidia = [bool]($gpus -match 'NVIDIA')
$hasQsvDll = Test-ObsEncoderDll -Root $obsRoot -DllName 'obs-qsv11.dll'
$hasNvencDll = Test-ObsEncoderDll -Root $obsRoot -DllName 'obs-nvenc.dll'

if ($Encoder -eq 'Auto') {
    if ($isIntel -and $hasQsvDll) {
        $Encoder = 'QSV'
    }
    elseif ($isNvidia -and $hasNvencDll) {
        $Encoder = 'NVENC'
    }
    else {
        $Encoder = 'X264'
    }
}

$cqpEquivalent = [Math]::Min(23, [Math]::Max(16, $Quality + 6))

switch ($Encoder) {
    'QSV' {
        $recordEncoderId = 'obs_qsv11_v2'
        $recordSettings = [ordered]@{
            __ver         = 2
            rate_control  = 'ICQ'
            icq_quality   = $Quality
            target_usage  = 'TU1'
            profile       = 'high'
            keyint_sec    = 2
            latency       = 'normal'
            bframes       = 3
            cqp           = 23
            bitrate       = 5000
            max_bitrate   = 6000
            repeat_headers = $false
        }
        $streamSettings = [ordered]@{
            __ver        = 2
            rate_control = 'CBR'
            bitrate      = $StreamBitrate
            max_bitrate  = $StreamBitrate
            target_usage = 'TU4'
            profile      = 'high'
            keyint_sec   = 2
            latency      = 'normal'
            bframes      = 3
            cqp          = 23
            icq_quality  = 23
            repeat_headers = $false
        }
    }
    'NVENC' {
        $recordEncoderId = 'obs_nvenc_h264_tex'
        $recordSettings = [ordered]@{
            rate_control = 'CQP'
            cqp          = $cqpEquivalent
            preset       = 'p5'
            tune         = 'hq'
            profile      = 'high'
            keyint_sec   = 2
            lookahead    = $false
        }
        $streamSettings = [ordered]@{
            rate_control = 'CBR'
            bitrate      = $StreamBitrate
            max_bitrate  = $StreamBitrate
            preset       = 'p5'
            tune         = 'hq'
            profile      = 'high'
            keyint_sec   = 2
            lookahead    = $false
        }
    }
    default {
        $Encoder = 'X264'
        $recordEncoderId = 'obs_x264'
        $recordSettings = [ordered]@{
            rate_control = 'CRF'
            crf          = $cqpEquivalent
            preset       = 'veryfast'
            profile      = 'high'
            keyint_sec   = 2
            tune         = 'none'
        }
        $streamSettings = [ordered]@{
            rate_control = 'CBR'
            bitrate      = $StreamBitrate
            preset       = 'veryfast'
            profile      = 'high'
            keyint_sec   = 2
            tune         = 'none'
        }
    }
}

$videosDir = Join-Path $env:USERPROFILE 'Videos'
if (-not (Test-Path -LiteralPath $videosDir)) {
    New-Item -ItemType Directory -Path $videosDir -Force | Out-Null
}
$videosDirEscaped = Escape-ObsPath -Path $videosDir

$backupDir = Join-Path $configRoot ("backup-auto-pro-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))

Write-Step "Profile        : $profileName"
Write-Step "Encoder        : $Encoder"
Write-Step "FPS            : $Fps"
Write-Step "Recording      : ${RecordWidth}x${RecordHeight}, quality $Quality"
Write-Step "Streaming      : ${StreamWidth}x${StreamHeight}, $StreamBitrate kbps"
Write-Step "Stream+Record  : enabled together"
Write-Step "DryRun         : $($DryRun.IsPresent)"

if ($DryRun) {
    Write-Step 'DryRun complete. No files changed.'
    return
}

# Backup before any write.
New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
$backupTargets = @(
    $globalIni,
    $basicIni,
    (Join-Path $profileDir 'service.json'),
    (Join-Path $profileDir 'streamEncoder.json'),
    (Join-Path $profileDir 'recordEncoder.json')
)
foreach ($file in $backupTargets) {
    if (Test-Path -LiteralPath $file) {
        Copy-Item -LiteralPath $file -Destination (Join-Path $backupDir (Split-Path -Leaf $file)) -Force
    }
}
$scenesJson = Join-Path $configRoot 'basic\scenes\Untitled.json'
if (Test-Path -LiteralPath $scenesJson) {
    Copy-Item -LiteralPath $scenesJson -Destination (Join-Path $backupDir 'scenes_Untitled.json') -Force
}
Write-Step "Backup         : $backupDir"

# Close OBS so it cannot overwrite our writes on exit.
if ($obsWasRunning -and -not $NoClose) {
    Write-Step 'Closing OBS gracefully...'
    try {
        Get-Process obs64 -ErrorAction SilentlyContinue | ForEach-Object {
            $_.CloseMainWindow() | Out-Null
        }
        Start-Sleep -Seconds 3
        Get-Process obs64 -ErrorAction SilentlyContinue | ForEach-Object {
            try { Stop-Process -Id $_.Id -Force -ErrorAction Stop } catch { }
        }
        Start-Sleep -Seconds 1
    }
    catch {
        Write-Step "Warning while closing OBS: $($_.Exception.Message)"
    }
}

# Read current files.
$basicMap = Get-IniMap -Path $basicIni
$globalMap = Get-IniMap -Path $globalIni

# Output mode + file naming.
Set-IniValue $basicMap 'Output' 'Mode' 'Advanced'
Set-IniValue $basicMap 'Output' 'FilenameFormatting' '%CCYY-%MM-%DD %hh-%mm-%ss'

# Advanced output: separate stream and recording encoders.
Set-IniValue $basicMap 'AdvOut' 'ApplyServiceSettings' 'true'
Set-IniValue $basicMap 'AdvOut' 'Encoder' $recordEncoderId
Set-IniValue $basicMap 'AdvOut' 'RescaleRes' "${StreamWidth}x${StreamHeight}"
Set-IniValue $basicMap 'AdvOut' 'RescaleFilter' '2'
Set-IniValue $basicMap 'AdvOut' 'RecType' 'Standard'
Set-IniValue $basicMap 'AdvOut' 'RecFilePath' $videosDirEscaped
Set-IniValue $basicMap 'AdvOut' 'RecFormat2' 'hybrid_mp4'
Set-IniValue $basicMap 'AdvOut' 'RecRescaleRes' ''
Set-IniValue $basicMap 'AdvOut' 'RecRescaleFilter' '0'
Set-IniValue $basicMap 'AdvOut' 'RecTracks' '1'
Set-IniValue $basicMap 'AdvOut' 'RecEncoder' $recordEncoderId
Set-IniValue $basicMap 'AdvOut' 'Track1Bitrate' '192'
Set-IniValue $basicMap 'AdvOut' 'AudioEncoder' 'ffmpeg_aac'
Set-IniValue $basicMap 'AdvOut' 'RecAudioEncoder' 'ffmpeg_aac'
Set-IniValue $basicMap 'AdvOut' 'RecRB' 'false'
Set-IniValue $basicMap 'AdvOut' 'RecSplitFileTime' '15'
Set-IniValue $basicMap 'AdvOut' 'RecSplitFileSize' '2048'

# Video: 1080p canvas, custom FPS, native recording, downscaled stream.
Set-IniValue $basicMap 'Video' 'BaseCX' '1920'
Set-IniValue $basicMap 'Video' 'BaseCY' '1080'
Set-IniValue $basicMap 'Video' 'OutputCX' "$RecordWidth"
Set-IniValue $basicMap 'Video' 'OutputCY' "$RecordHeight"
Set-IniValue $basicMap 'Video' 'FPSType' '1'
Set-IniValue $basicMap 'Video' 'FPSCommon' "$Fps"
Set-IniValue $basicMap 'Video' 'FPSInt' "$Fps"
Set-IniValue $basicMap 'Video' 'FPSNum' "$Fps"
Set-IniValue $basicMap 'Video' 'FPSDen' '1'
Set-IniValue $basicMap 'Video' 'ScaleType' 'bicubic'
Set-IniValue $basicMap 'Video' 'ColorFormat' 'NV12'
Set-IniValue $basicMap 'Video' 'ColorSpace' '709'
Set-IniValue $basicMap 'Video' 'ColorRange' 'Partial'

# Hotkeys.
Set-IniValue $basicMap 'Hotkeys' 'OBSBasic.StartRecording' '{"bindings":[{"key":"OBS_KEY_F9"}]}'
Set-IniValue $basicMap 'Hotkeys' 'OBSBasic.StopRecording' '{"bindings":[{"key":"OBS_KEY_F10"}]}'

# Global behavior: record while streaming, keep recording after stream stops.
Set-IniValue $globalMap 'BasicWindow' 'RecordWhenStreaming' 'true'
Set-IniValue $globalMap 'BasicWindow' 'KeepRecordingWhenStreamStops' 'true'
Set-IniValue $globalMap 'BasicWindow' 'ReplayBufferWhileStreaming' 'false'
Set-IniValue $globalMap 'BasicWindow' 'KeepReplayBufferStreamStops' 'false'
Set-IniValue $globalMap 'General' 'ProcessPriority' 'AboveNormal'
Set-IniValue $globalMap 'Audio' 'DisableAudioDucking' 'true'

# Encoder JSON files (stream settings are CBR, recording settings are quality-based).
Write-JsonFile -Path (Join-Path $profileDir 'streamEncoder.json') -Object $streamSettings
Write-JsonFile -Path (Join-Path $profileDir 'recordEncoder.json') -Object $recordSettings

# YouTube RTMPS service, with an EMPTY key. The user pastes the key in OBS.
$serviceJson = Join-Path $profileDir 'service.json'
if (-not (Test-Path -LiteralPath $serviceJson)) {
    $serviceObject = [ordered]@{
        type     = 'rtmp_common'
        settings = [ordered]@{
            service                = 'YouTube - RTMPS'
            protocol               = 'RTMPS'
            server                 = 'rtmps://a.rtmps.youtube.com:443/live2'
            bwtest                 = $false
            key                    = ''
            stream_key_link        = 'https://www.youtube.com/live_dashboard'
            multitrack_video_name  = 'Multitrack Video'
            multitrack_video_disclaimer = 'Multitrack Video automatically optimizes your stream settings.'
        }
    }
    Write-JsonFile -Path $serviceJson -Object $serviceObject
}

Write-IniMap -Map $basicMap -Path $basicIni
Write-IniMap -Map $globalMap -Path $globalIni

Write-Step 'Settings written successfully.'

if ($obsWasRunning -and -not $NoClose -and $obsExe) {
    Write-Step 'Relaunching OBS...'
    Start-Process -FilePath $obsExe -WorkingDirectory (Split-Path -Parent $obsExe)
}

Write-Step 'Done. Use F9/F10 or the OBS buttons. Start Streaming also starts recording.'
