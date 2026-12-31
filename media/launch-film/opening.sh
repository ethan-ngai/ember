#!/bin/bash
# Renders the opening shot again and puts it in front of the rest of the film. Then run ./finish.sh encode.
set -e
cd "$(dirname "$0")"
uv run film.py footage/opening.mp4 --span 0-4.8 --scale 2
ffmpeg -v error -y -i footage/opening.mp4 -i footage/picture.mp4 -filter_complex "[1:v]trim=start_frame=288,setpts=PTS-STARTPTS[rest];[0:v][rest]concat=n=2:v=1,setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709[v]" -map "[v]" \
  -c:v libx264 -preset fast -crf 9 -colorspace bt709 -color_primaries bt709 -color_trc bt709 footage/joined.mp4
mv footage/joined.mp4 footage/picture.mp4
