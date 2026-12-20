#!/usr/bin/env bash
# Regenerates the two test tones. Synthesised sine waves: no recording, nobody's copyright.
# Run from own-app/:  bash scripts/make-test-audio.sh
set -euo pipefail
docker run --rm -v "$(pwd -W 2>/dev/null || pwd):/w" -w /w debian:bookworm-slim bash -c '
  apt-get update -qq && apt-get install -y -qq --no-install-recommends sox lame >/dev/null
  tone() {  # tone <hz> <seconds> <out.mp3> <sample-rate-khz>
    sox -n -r 48000 -c 2 -b 16 /tmp/t.wav synth "$2" sine "$1" vol 0.3 fade 0.05 "$2" 0.05
    lame --quiet -b 64 --resample "$4" --add-id3v2 --tt "test tone $1 Hz" /tmp/t.wav "$3"
  }
  tone 440 5 tracks/default-tone-440hz.mp3 48       # Opus-native rate
  tone 660 3 scripts/fixtures/upload-tone-660hz.mp3 44.1  # exercises the resampler
  ls -l tracks/*.mp3 scripts/fixtures/*.mp3'
