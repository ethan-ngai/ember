#!/bin/bash
# The whole film: score, picture in 4K, then a 4K master and a light 1080p copy for the web.
# ./finish.sh encode keeps the picture as it is.
set -e
cd "$(dirname "$0")"; mkdir -p out
uv run score.py footage/score.wav
[ "$1" = encode ] || uv run film.py footage/picture.mp4 --scale 2
color="-colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv -movflags +faststart"
sound="-map 0:v -map 1:a -af loudnorm=I=-15:TP=-1.2:LRA=11 -ar 48000 -c:a aac"
ffmpeg -v error -y -i footage/picture.mp4 -i footage/score.wav $sound -vf setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709 -b:a 256k -c:v libx264 -preset slow -crf 17 -profile:v high -pix_fmt yuv420p $color out/ember-launch-4k.mp4
ffmpeg -v error -y -i footage/picture.mp4 -i footage/score.wav $sound -b:a 160k -vf scale=1920:-2:flags=lanczos,setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709 -c:v libx264 -preset veryslow -crf 21 -x264-params aq-mode=3 -profile:v high -pix_fmt yuv420p $color out/ember-launch-1080p.mp4
ffmpeg -v error -y -ss 14.1 -i footage/picture.mp4 -frames:v 1 -q:v 2 out/poster.jpg
