param([string[]]$Kinds = @('grass','sand','neon','snow','space'))
# Assemble separately restored overlapping tiles at their native resolution.
# Sources: built-in imagegen, 1188x1324. Core 1104x1240, overlap 84 pixels.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.IO;
public static class TrackDetailAssembler {
  const int W=4416, H=2480, CW=1104, CH=1240, P=42;
  public static void Build(string input, string output, string preview, string prefix) {
    byte[] pixels = new byte[W*H*4];
    float[] weights = new float[W*H];
    for(int row=0;row<2;row++) for(int col=0;col<4;col++) {
      using(var source = new Bitmap(Path.Combine(input,col+"_"+row+".png"))) {
        if(source.Width!=1188 || source.Height!=1324) throw new Exception("Unexpected tile size");
        var data=source.LockBits(new Rectangle(0,0,source.Width,source.Height),ImageLockMode.ReadOnly,PixelFormat.Format32bppArgb);
        byte[] src=new byte[data.Stride*source.Height];
        Marshal.Copy(data.Scan0,src,0,src.Length);
        source.UnlockBits(data);
        for(int y=0;y<source.Height;y++) for(int x=0;x<source.Width;x++) {
          int gx=col*CW-P+x, gy=row*CH-P+y;
          if(gx<0 || gy<0 || gx>=W || gy>=H) continue;
          float wx=1,wy=1;
          if(col>0) wx=Math.Min(wx,x/(2f*P));
          if(col<3) wx=Math.Min(wx,(source.Width-1-x)/(2f*P));
          if(row>0) wy=Math.Min(wy,y/(2f*P));
          if(row<1) wy=Math.Min(wy,(source.Height-1-y)/(2f*P));
          float weight=wx*wy;
          if(weight<=0) continue;
          int index=gy*W+gx, dst=index*4, si=y*data.Stride+x*4;
          float old=weights[index], total=old+weight;
          for(int c=0;c<3;c++) pixels[dst+c]=(byte)Math.Round((pixels[dst+c]*old+src[si+c]*weight)/total);
          pixels[dst+3]=255;
          weights[index]=total;
        }
      }
    }
    foreach(float weight in weights) if(weight<=0) throw new Exception("Uncovered output pixel");
    using(var full = new Bitmap(W,H,PixelFormat.Format32bppArgb)) {
      var data=full.LockBits(new Rectangle(0,0,W,H),ImageLockMode.WriteOnly,PixelFormat.Format32bppArgb);
      Marshal.Copy(pixels,0,data.Scan0,pixels.Length);
      full.UnlockBits(data);
      full.Save(preview,ImageFormat.Png);
      using(var attr=new ImageAttributes()) {
        attr.SetWrapMode(System.Drawing.Drawing2D.WrapMode.TileFlipXY);
        for(int row=0;row<2;row++) for(int col=0;col<4;col++) {
          using(var tile=new Bitmap(CW+16,CH+16)) using(var g=Graphics.FromImage(tile)) {
            g.DrawImage(full,new Rectangle(0,0,tile.Width,tile.Height),col*CW-8,row*CH-8,tile.Width,tile.Height,GraphicsUnit.Pixel,attr);
            tile.Save(Path.Combine(output,prefix+"_"+col+"_"+row+".png"),ImageFormat.Png);
          }
        }
      }
    }
  }
}
"@
$root = Split-Path $PSScriptRoot -Parent
foreach ($kind in $Kinds) {
    $inputDir = Join-Path $root ('art/track_detail/' + $kind)
    $outputDir = Join-Path $root 'assets/env/tracks/hires'
    $prefix = $kind + '-detail-v1'
    [TrackDetailAssembler]::Build($inputDir, $outputDir, (Join-Path $inputDir 'assembled.png'), $prefix)
    $full = [System.Drawing.Bitmap]::new((Join-Path $inputDir 'assembled.png'))
    $thumb = [System.Drawing.Bitmap]::new(1104,620)
    $g = [System.Drawing.Graphics]::FromImage($thumb)
    $g.DrawImage($full,0,0,1104,620)
    $thumb.Save((Join-Path $inputDir 'preview.jpg'),[System.Drawing.Imaging.ImageFormat]::Jpeg)
    $g.Dispose(); $thumb.Dispose(); $full.Dispose()
    foreach ($file in Get-ChildItem -LiteralPath $outputDir -Filter ($prefix + '_*.png')) {
        if (-not (Test-Path -LiteralPath ($file.FullName + '.import'))) {
            $settings = "[remap]`nimporter=`"texture`"`ntype=`"CompressedTexture2D`"`n[params]`ncompress/mode=2`ncompress/high_quality=true`nmipmaps/generate=true`nprocess/size_limit=0`ndetect_3d/compress_to=0`n"
            [System.IO.File]::WriteAllText(($file.FullName + '.import'), $settings, [System.Text.UTF8Encoding]::new($false))
        }
    }
    Write-Output "Built ${kind}: 4416x2480, eight 1120x1256 tiles including gutters."
}