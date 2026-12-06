#!/data/data/com.termux/files/usr/bin/bash

document_is_video_file() {
  local ext="${1##*.}"
  ext="${ext,,}"
  case "$ext" in
    mp4|mkv|mov|avi|webm|m4v|3gp|mpeg|mpg) return 0 ;;
    *) return 1 ;;
  esac
}

document_compress_video() {
  local src="$1" choice crf scale preset outdir name stem output suffix rc
  local duration progress_file log_file pid elapsed current percent remaining
  local speed bar_width filled empty time_str eta_str bytes_src bytes_out savings
  local speed_num

  [[ -f "$src" && -r "$src" ]] || { err "Video unavailable."; return 1; }
  command -v ffmpeg >/dev/null 2>&1 || { err "Install FFmpeg: pkg install ffmpeg"; return 1; }
  command -v ffprobe >/dev/null 2>&1 || { err "FFprobe unavailable."; return 1; }

  banner "VIDEO COMPRESSION"
  printf 'File: %s\nSize: %s\n\n' "$src" "$(document_file_size "$src")"

  printf '%s\n' \
    " 1) Light (original resolution)" \
    " 2) Balanced (720p maximum)" \
    " 3) Small (480p maximum)" \
    " 4) Custom" \
    " 0) Cancel"

  ask_choice "Preset: " choice "1 2 3 4 0" || return 1

  case "$choice" in
    0) return 0 ;;
    1) preset=light; crf=27; scale="" ;;
    2) preset=balanced; crf=28; scale="scale='min(1280,iw)':-2" ;;
    3) preset=small; crf=30; scale="scale='min(854,iw)':-2" ;;
    4)
       ask_choice "Resolution: 1) Original 2) 720p max 3) 480p max: " choice "1 2 3" || return 1
       case "$choice" in
         1) scale="" ;;
         2) scale="scale='min(1280,iw)':-2" ;;
         3) scale="scale='min(854,iw)':-2" ;;
       esac
       ask_pattern "CRF 18-35 (higher = smaller, lower quality): " crf '^(1[89]|2[0-9]|3[0-5])$' "CRF must be 18-35." || return 1
       preset=custom
       ;;
    *) return 1 ;;
  esac

  outdir="$DOC_DIR/CompressedVideos"
  mkdir -p "$outdir" || { err "Cannot create output directory."; return 1; }

  name="${src##*/}"
  stem="${name%.*}"
  output="$outdir/${stem}_${preset}.mp4"
  suffix=1

  while [[ -e "$output" ]]; do
    output="$outdir/${stem}_${preset}_$suffix.mp4"
    ((suffix+=1))
  done

  duration="$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$src" 2>/dev/null)"
  if [[ ! "$duration" =~ ^[0-9]+([.][0-9]+)?$ ]] || ! awk "BEGIN { exit !($duration > 0) }"; then
    err "Could not determine video duration."
    return 1
  fi

  progress_file="$(mktemp)"
  log_file="$(mktemp)"
  bar_width=20

  info "Encoding with fast software encoder..."

  if [[ -n "$scale" ]]; then
    ffmpeg -y -hide_banner -loglevel error -nostats \
      -i "$src" -vf "$scale" \
      -c:v libx264 -preset ultrafast -crf "$crf" \
      -c:a aac -b:a 96k -movflags +faststart \
      -progress "$progress_file" "$output" > /dev/null 2>"$log_file" &
  else
    ffmpeg -y -hide_banner -loglevel error -nostats \
      -i "$src" \
      -c:v libx264 -preset ultrafast -crf "$crf" \
      -c:a aac -b:a 96k -movflags +faststart \
      -progress "$progress_file" "$output" > /dev/null 2>"$log_file" &
  fi

  pid=$!
  SECONDS=0

  while kill -0 "$pid" 2>/dev/null; do
    current="$(awk -F= '$1=="out_time_us" {v=$2} END {print v+0}' "$progress_file" 2>/dev/null)"
    speed="$(awk -F= '$1=="speed" {v=$2} END {print v}' "$progress_file" 2>/dev/null)"
    elapsed=$SECONDS

    percent="$(awk -v c="$current" -v d="$duration" 'BEGIN {p=(c/1000000)/d*100; if(p>100)p=100; if(p<0)p=0; printf "%d",p}')"
    speed_num="${speed%x}"

    remaining="$(awk -v c="$current" -v d="$duration" -v s="$speed_num" -v e="$elapsed" 'BEGIN {t=c/1000000; if(s+0>0 && t<d) printf "%d",(d-t)/(s+0); else if(t>0 && t<d) printf "%d",e*(d-t)/t; else print 0}')"

    filled=$((percent * bar_width / 100))
    empty=$((bar_width - filled))

    printf -v time_str '%02d:%02d' $((elapsed/60)) $((elapsed%60))
    printf -v eta_str '%02d:%02d' $((remaining/60)) $((remaining%60))

    printf '\r\033[K['
    printf '%*s' "$filled" '' | tr ' ' '#'
    printf '%*s' "$empty" '' | tr ' ' '-'
    printf '] %3s%% | %s | Elapsed: %s | ETA: %s' \
      "$percent" "${speed:-0x}" "$time_str" "$eta_str"

    sleep 1
  done

  wait "$pid"
  rc=$?

  elapsed=$SECONDS
  printf '\r\033[K['
  printf '%*s' "$bar_width" '' | tr ' ' '#'
  printf '] 100%% | Elapsed: %02d:%02d\n' $((elapsed/60)) $((elapsed%60))

  if (( rc == 0 )) && [[ -s "$output" ]]; then
    # Verify that the compressed output contains a readable video stream.
    local output_video output_duration
    output_video="$(ffprobe -v error -select_streams v:0 \
      -show_entries stream=codec_type -of csv=p=0 "$output" 2>/dev/null)"
    output_duration="$(ffprobe -v error -show_entries format=duration \
      -of default=noprint_wrappers=1:nokey=1 "$output" 2>/dev/null)"

    if [[ "$output_video" != "video" ]] ||
       [[ ! "$output_duration" =~ ^[0-9]+([.][0-9]+)?$ ]] ||
       ! awk "BEGIN { exit !($output_duration > 0) }"; then
      rm -f "$progress_file" "$log_file" "$output"
      err "Output verification failed. Original preserved."
      return 1
    fi

    bytes_src=$(stat -c '%s' "$src" 2>/dev/null)
    bytes_out=$(stat -c '%s' "$output" 2>/dev/null)

    printf '\nOriginal: %s\nCompressed: %s\n' \
      "$(document_file_size "$src")" "$(document_file_size "$output")"

    if [[ "$bytes_src" =~ ^[0-9]+$ && "$bytes_out" =~ ^[0-9]+$ ]] &&
       (( bytes_src > 0 )); then
      savings=$((100*(bytes_src-bytes_out)/bytes_src))

      if (( savings > 0 )); then
        ok "About $savings% smaller."
      else
        warn "Compressed file is not smaller than the original."
      fi
    fi

    ok "Compression successful and output verified."
    info "Saved: $output"

    command -v termux-media-scan >/dev/null 2>&1 &&
      termux-media-scan "$output" >/dev/null 2>&1 || true

    printf '\n'
    info "What would you like to do with the original?"
    printf '  1) Delete original (free %s)\n' "$(document_file_size "$src")"
    printf '  2) Keep original\n'

    choice=2
    if ! ask_choice "Choose [1-2]: " choice "1 2"; then
      choice=2
    fi

    if [[ "$choice" == "1" ]]; then
      if [[ -f "$src" && "$src" != "$output" ]]; then
        if rm -- "$src"; then
          ok "Original deleted. Storage space reclaimed."
        else
          warn "Could not delete original. It has been kept."
        fi
      else
        warn "Original file is unavailable or unsafe to delete."
      fi
    else
      info "Original kept."
    fi

    rm -f "$progress_file" "$log_file"
    return 0
  fi

  printf '\n'
  cat "$log_file"
  rm -f "$progress_file" "$log_file" "$output"
  err "Compression failed. Original unchanged."
  return 1
}
