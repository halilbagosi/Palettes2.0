#!/bin/zsh
#
# clips.sh: builds the What's New recordings from simulator screen recordings.
#
#   tools/whats-new/clips.sh <manifest.tsv> <recordings-folder> [--prune] [name-filter]
#
# For each manifest row (see 1.3.2.tsv) it:
#   1. masters the recording: trims it, squeezes idle stretches, retimes it
#      to 60 fps, holds any HOLD frames and the last frame 1.2 s (lossless,
#      cached);
#   2. encodes the master as HEVC at the size the app draws that device's
#      screen, into an asset-catalog data set marked for the iPhone or iPad
#      idiom, so App Store thinning sends each device only its own;
#   3. picks the cheapest quality setting (CRF) whose clip, compared with the
#      master at that size, scores VMAF mean >= MIN_MEAN and 5th-percentile
#      frame >= MIN_P5; fails if even CRF MIN_CRF can't.
#
# --prune removes WhatsNew data sets that aren't in the manifest (the last
# release's clips). JOBS clips are done at once (default 3). Needs ffmpeg
# with libx265 and libvmaf (Homebrew's has both).
#
set -euo pipefail

ROOT=${0:A:h:h:h}
OUT=$ROOT/Palettes/Utilities/Assets.xcassets/WhatsNew
CACHE=${TMPDIR:-/tmp}/whats-new-masters
JOBS=${JOBS:-3}

# Quality bar, measured at the drawn size. VMAF 94 is past the point where a
# difference from the master is visible on a phone at arm's length; the p5
# floor keeps the busiest moments (a pinch-zoom over a photo) from smearing.
MIN_MEAN=${MIN_MEAN:-94}
MIN_P5=${MIN_P5:-90}
# CRF search: start here, step 2 cheaper while it passes, 2 better while not.
START_CRF=${START_CRF:-29}
MAX_CRF=${MAX_CRF:-35}
MIN_CRF=${MIN_CRF:-19}
# x265 defaults, plus one keyframe per clip: they loop from the start and
# little of the screen changes between frames. (Tried: no-SAO / lighter
# deblocking and 10-bit; neither beat this per byte on these clips.)
X265="log-level=error:keyint=600:min-keyint=600"

# Width of each device frame's screen as the card draws it, in device
# pixels, on the largest device of its kind (iPhone Pro Max, 13-inch iPad;
# the iPad's card is a form sheet the same size on every iPad). Clips are
# encoded at this width so the screen shows them about pixel for pixel.
# Re-measure if the card's layout changes (see README.md).
typeset -A WIDTH IDIOM
WIDTH=(iphone 690  ipad-portrait 420  ipad-landscape 580  duo-inner-portrait 940  duo-inner-landscape 1100  duo-outer 500)
IDIOM=(iphone iphone  ipad-portrait ipad  ipad-landscape ipad  duo-inner-portrait iphone  duo-inner-landscape iphone  duo-outer iphone)

device_of() {
  local name=$1 d
  for d in ${(k)WIDTH}; do [[ $name == *-$d-light || $name == *-$d-dark ]] && { print $d; return }; done
  print -u2 "$name: no known device in the name"; return 1
}

master() { # <recording.mov> <trims> -> path of the lossless master
  local mov=$1 trims=$2 START=0 ENDCUT=0 CUT="" HOLD=""
  eval "${trims:-:}"
  local key=$(print -n "$mov|$START|$ENDCUT|$CUT|$HOLD|$(stat -f %m $mov)" | shasum | cut -c1-12)
  local m=$CACHE/${mov:t:r}-$key.mkv
  if [[ ! -f $m ]]; then
    local cutf="" holdf="" expr="" r
    if [[ -n $CUT ]]; then
      for r in ${(s:;:)CUT}; do expr+="${expr:++}between(t\\,${r%,*}\\,${r#*,})"; done
      cutf=",select='not($expr)',setpts=N/60/TB"
    fi
    if [[ -n $HOLD ]]; then # latest first, so earlier frame numbers stay put
      for r in ${(Oa)${(s:;:)HOLD}}; do
        holdf+=",loop=loop=$(printf %.0f $(( ${r#*,} * 60 ))):size=1:start=$(printf %.0f $(( ${r%,*} * 60 )))"
      done
      holdf+=",setpts=N/60/TB"
    fi
    local dur=$(ffprobe -v error -show_entries format=duration -of csv=p=0 $mov)
    local len=$(python3 -c "print(max(0.5, $dur - $START - $ENDCUT))")
    ffmpeg -v error -y -ss $START -t $len -i $mov -an \
      -vf "fps=60,mpdecimate=hi=64*4:lo=64*2:frac=0.2:max=20,setpts=N/60/TB${cutf}${holdf},tpad=stop_mode=clone:stop_duration=1.2,format=yuv420p" \
      -r 60 -c:v ffv1 -level 3 $m.$$.mkv
    mv $m.$$.mkv $m
  fi
  print $m
}

encode() { # <master> <width> <crf> <out>
  ffmpeg -v error -y -i $1 -an -vf "scale=$2:-2:flags=lanczos,format=yuv420p" -r 60 \
    -c:v libx265 -preset slower -crf $3 -x265-params $X265 -tag:v hvc1 -movflags +faststart $4
}

score() { # <clip> <master> -> "mean p5", at the clip's own size
  local clip=$1 m=$2 w h log=$CACHE/vmaf-$$-$RANDOM.json
  IFS=, read w h <<< "$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 $clip)"
  # Both renumbered at 60 fps: the master's container rounds timestamps.
  ffmpeg -v error -i $clip -i $m -lavfi \
    "[0:v]format=yuv420p,setpts=N/60/TB[d];[1:v]scale=${w}:${h}:flags=lanczos,format=yuv420p,setpts=N/60/TB[r];[d][r]libvmaf=n_threads=4:log_fmt=json:log_path=$log" \
    -f null -
  python3 -c "
import json; f=sorted(x['metrics']['vmaf'] for x in json.load(open('$log'))['frames'])
print(f'{sum(f)/len(f):.2f} {f[len(f)//20]:.2f}')"
  rm -f $log
}

passes() { (( $1 >= MIN_MEAN && $2 >= MIN_P5 )) }

# One clip: <name> <recording.mov> <trims>. Prints its result line.
one() {
  local name=$1 mov=$2 trims=$3 dev m set clip tmp crf best="" bestscore="" s mean p5
  dev=$(device_of $name)
  m=$(master $mov "$trims")
  set=$OUT/$name.dataset; mkdir -p $set
  clip=$set/$name.mp4; tmp=$CACHE/$name.$$.mp4
  crf=$START_CRF
  encode $m ${WIDTH[$dev]} $crf $tmp; read mean p5 <<< "$(score $tmp $m)"
  if passes $mean $p5; then
    best=$crf; bestscore="$mean $p5"; mv $tmp $clip
    while (( crf + 2 <= MAX_CRF )); do
      (( crf += 2 )); encode $m ${WIDTH[$dev]} $crf $tmp; read mean p5 <<< "$(score $tmp $m)"
      passes $mean $p5 || break
      best=$crf; bestscore="$mean $p5"; mv $tmp $clip
    done
  else
    while (( crf - 2 >= MIN_CRF )); do
      (( crf -= 2 )); encode $m ${WIDTH[$dev]} $crf $tmp; read mean p5 <<< "$(score $tmp $m)"
      if passes $mean $p5; then best=$crf; bestscore="$mean $p5"; mv $tmp $clip; break; fi
    done
    [[ -z $best ]] && { best="$crf!"; bestscore="$mean $p5"; mv $tmp $clip; }
  fi
  rm -f $tmp
  cat > $set/Contents.json <<EOF
{
  "data" : [
    {
      "filename" : "$name.mp4",
      "idiom" : "${IDIOM[$dev]}",
      "universal-type-identifier" : "public.mpeg-4"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
EOF
  read mean p5 <<< "$bestscore"
  printf '%-44s %6d KB  crf %-4s VMAF %6s  p5 %6s\n' $name $(( $(stat -f %z $clip) / 1024 )) $best $mean $p5
}

# Worker mode, run by xargs below: one manifest row, tab-separated.
if [[ ${1:-} == --row ]]; then IFS=$'\t' read -r n r t <<< "$2"; one "$n" "$r" "${t:-}"; exit; fi

MANIFEST=${1:?manifest.tsv}; RECS=${2:?recordings folder}; shift 2
RECS=${RECS:A}
PRUNE=0; FILTER=""
for a in "$@"; do [[ $a == --prune ]] && PRUNE=1 || FILTER=$a; done

mkdir -p $OUT $CACHE
[[ -f $OUT/Contents.json ]] || printf '{\n  "info" : {\n    "author" : "xcode",\n    "version" : 1\n  }\n}\n' > $OUT/Contents.json

typeset -a names rows
while IFS=$'\t' read -r name rec trims; do
  [[ -z $name || $name == \#* ]] && continue
  names+=$name
  [[ -n $FILTER && $name != *$FILTER* ]] && continue
  [[ -f $RECS/$rec.mov ]] || { print -u2 "$name: $RECS/$rec.mov not found"; exit 1; }
  rows+=("$name"$'\t'"$RECS/$rec.mov"$'\t'"${trims:-}")
done < $MANIFEST

export MIN_MEAN MIN_P5 START_CRF MAX_CRF MIN_CRF TMPDIR=${TMPDIR:-/tmp}
LOG=$CACHE/run-$$.txt
print -rN -- $rows | xargs -0 -P $JOBS -n 1 ${0:A} --row | tee $LOG

if (( PRUNE )); then
  for s in $OUT/*.dataset(N); do
    n=${s:t:r}
    (( ${names[(Ie)$n]} )) || { rm -rf $s; print "pruned $n"; }
  done
fi

total_iphone=0; total_ipad=0
for s in $OUT/*.dataset(N); do
  sz=$(stat -f %z $s/*.mp4)
  if grep -q '"ipad"' $s/Contents.json; then (( total_ipad += sz )); else (( total_iphone += sz )); fi
done
print "download: iPhone $(( total_iphone / 1024 )) KB, iPad $(( total_ipad / 1024 )) KB"
if grep -q 'crf [0-9]*!' $LOG; then print -u2 "below the quality bar even at CRF $MIN_CRF: see lines marked !"; exit 1; fi
