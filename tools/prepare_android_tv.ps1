param([string]$TemplateZip)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$template = Join-Path $projectRoot 'android/build'
if (!(Test-Path -LiteralPath (Join-Path $template 'build.gradle'))) {
    if (!$TemplateZip) {
        throw 'Install the matching Godot Android Gradle build template or pass -TemplateZip with android_source.zip.'
    }
    Expand-Archive -LiteralPath $TemplateZip -DestinationPath $template
    $versionFile = Join-Path (Split-Path -Parent $TemplateZip) 'version.txt'
    Copy-Item -LiteralPath $versionFile -Destination (Join-Path $projectRoot 'android/.build_version')
    New-Item -ItemType File -Path (Join-Path $projectRoot 'android/.gdignore') -Force | Out-Null
}

$overlay = Join-Path $projectRoot 'store/android_tv'
$flavor = Join-Path $template 'src/standard'
$drawable = Join-Path $flavor 'res/drawable-xhdpi'
[IO.Directory]::CreateDirectory($drawable) | Out-Null
Copy-Item -LiteralPath (Join-Path $overlay 'AndroidManifest.xml') -Destination $flavor
Copy-Item -LiteralPath (Join-Path $overlay 'tv_banner.png') -Destination $drawable
