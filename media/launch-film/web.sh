#!/bin/bash
# Light copies for the web, from the 4K picture: run finish.sh first, it makes the sound.
# AV1 is 8-bit on purpose: Chrome rounds 10-bit down and tints dark pictures green. The player adds its grain, which hides
# the bands in the dark for next to nothing. HEVC is for Apple devices without an AV1 decoder, H.264 for everything else, at
# levels that older phones take.
set -e
cd "$(dirname "$0")"; mkdir -p out/web; web=$PWD/out/web/ember-film
color="-colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv -pix_fmt yuv420p"
input="-i footage/picture.mp4 -i out/ember-launch-4k.mp4 -map 0:v -map 1:a -c:a aac -b:a 128k -movflags +faststart -g 150"
av1="-c:v libsvtav1 -preset 3 -svtav1-params tune=0:film-grain=6:film-grain-denoise=0"
# Browsers guess the colors of a file that does not name them.
tags=setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709
export SVT_LOG=1
for size in 1080:31:24:24:4.2 720:33:25:25:3.2; do
  IFS=: read -r height a b c level <<< "$size"; scale="-vf scale=-2:$height:flags=lanczos,$tags"
  ffmpeg -v error -y $input $scale $av1 -crf $a $color $web-$height.av1.mp4
  ffmpeg -v error -y $input $scale -c:v libx265 -preset slow -crf $b -tag:v hvc1 -x265-params log-level=error:aq-mode=3 $color $web-$height.hevc.mp4
  ffmpeg -v error -y $input $scale -c:v libx264 -preset veryslow -crf $c -profile:v high -level $level -x264-params aq-mode=3 $color $web-$height.h264.mp4
done
# The whole film as a picture: silent, plays by itself and repeats in an <img>.
ffmpeg -v error -y -i footage/picture.mp4 -an -vf fps=30,scale=-2:720:flags=lanczos,$tags $av1 -crf 36 -g 150 $color -loop 0 $web-720.avif
ffmpeg -v error -y -ss 14.1 -i footage/picture.mp4 -frames:v 1 -vf scale=1920:-2:flags=lanczos footage/poster.png
cd ../../apps/marketing
bun -e 'import sharp from "sharp"; const [from, to] = process.argv.slice(-2); const p = sharp(from);
await p.clone().avif({ quality: 65, effort: 6 }).toFile(to + "-poster.avif"); await p.clone().webp({ quality: 82 }).toFile(to + "-poster.webp"); await p.clone().jpeg({ quality: 80, mozjpeg: true }).toFile(to + "-poster.jpg");' "$OLDPWD/footage/poster.png" "$web"
