param(
    [Parameter(Mandatory=$true)][string]$InputDirectory,
    [string[]]$Kinds = @('grass','sand','neon','space','snow','district')
)
$ErrorActionPreference = 'Stop'
$outputDirectory = Join-Path $PSScriptRoot '../assets/env/tracks/hires'
New-Item -ItemType Directory -Force -Path $outputDirectory | Out-Null
foreach ($kind in $Kinds) {
    $inputFile = Join-Path $InputDirectory "$kind.png"
    if (-not (Test-Path -LiteralPath $inputFile)) { throw "Missing image: $inputFile" }
    $dimensions = & ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 $inputFile
    if ($LASTEXITCODE -ne 0 -or $dimensions.Trim() -ne '6688,3760') {
        throw "Expected a 6688x3760 source image: $inputFile"
    }
    # 6688x3760 -> eight 1688x1896 pieces, including an eight-pixel gutter.
    # Duplicate source pixels across borders prevent seams with filtering/mips.
    foreach ($row in 0..1) {
        foreach ($column in 0..3) {
            $filter = "pad=iw+16:ih+16:8:8,fillborders=left=8:right=8:top=8:bottom=8:mode=smear,crop=1688:1896:$($column*1672):$($row*1880)"
            $target = Join-Path $outputDirectory "${kind}_${column}_${row}.jpg"
            & ffmpeg -v error -y -i $inputFile -vf $filter -pix_fmt yuvj444p -q:v 2 -frames:v 1 $target
            if ($LASTEXITCODE -ne 0) { throw "Tile failed: $target" }
        }
    }
    Write-Output "HIRES TILES: $kind"
}
