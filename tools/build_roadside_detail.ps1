param([string[]]$Kinds = @('grass','sand','neon','space','snow','district'))
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path $PSScriptRoot -Parent
$sourceDir = Join-Path $projectRoot 'art/track_roadside'
$outputDir = Join-Path $projectRoot 'assets/env/tracks/roadside'
foreach ($kind in $Kinds) {
    if ($kind -notin @('grass','sand','neon','space','snow','district')) {
        throw "Unknown track: $kind"
    }
    $target = Join-Path $outputDir ($kind + '.png')
    Copy-Item -LiteralPath (Join-Path $sourceDir ($kind + '.png')) -Destination $target
    if (-not (Test-Path -LiteralPath ($target + '.import'))) {
        $settings = "[remap]`nimporter=`"texture`"`ntype=`"CompressedTexture2D`"`n[params]`ncompress/mode=2`ncompress/high_quality=true`nmipmaps/generate=true`nprocess/size_limit=1024`ndetect_3d/compress_to=0`n"
        [IO.File]::WriteAllText(($target + '.import'), $settings, [Text.UTF8Encoding]::new($false))
    }
    Write-Output "Built roadside detail: $kind (1024px import limit, BPTC/ASTC, mipmaps)"
}
