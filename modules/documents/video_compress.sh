#!/data/data/com.termux/files/usr/bin/bash

document_is_video_file() {
  local ext="${1##*.}"; ext="${ext,,}"
  case "$ext" in mp4|mkv|mov|avi|webm|m4v|3gp|mpeg|mpg) return 0 ;; *) return 1 ;; esac
}
document_compress_video() {
  local src="$1" choice crf scale preset outdir name stem output suffix rc bytes_src bytes_out savings
  [[ -f "$src" && -r "$src" ]] || { err "Video unavailable."; return 1; }
  command -v ffmpeg >/dev/null 2>&1 || { err "Install FFmpeg: pkg install ffmpeg"; return 1; }
  banner "VIDEO COMPRESSION"
  printf 'File: %s\nSize: %s\n\n' "$src" "$(document_file_size "$src")"
  printf '%s\n' " 1) Light (original resolution)" " 2) Balanced (720p maximum)" " 3) Small (480p maximum)" " 4) Custom" " 0) Cancel"
  ask_choice "Preset: " choice "1 2 3 4 0" || return 1
  case "$choice" in
    0) return 0 ;;
    1) preset=light; crf=27; scale="" ;;
    2) preset=balanced; crf=28; scale="scale='min(1280,iw)':-2" ;;
    3) preset=small; crf=30; scale="scale='min(854,iw)':-2" ;;
    4) ask_choice "Resolution: 1) Original 2) 720p max 3) 480p max: " choice "1 2 3" || return 1
       case "$choice" in 1) scale="" ;; 2) scale="scale='min(1280,iw)':-2" ;; 3) scale="scale='min(854,iw)':-2" ;; esac
       ask_pattern "CRF 18-35 (higher = smaller, lower quality): " crf '^(1[89]|2[0-9]|3[0-5])$' "CRF must be 18-35." || return 1
       preset=custom ;;
  esac
  outdir="$DOC_DIR/CompressedVideos"; mkdir -p "$outdir" || { err "Cannot create output directory."; return 1; }
  name="${src##*/}"; stem="${name%.*}"; output="$outdir/${stem}_${preset}.mp4"; suffix=1
  while [[ -e "$output" ]]; do output="$outdir/${stem}_${preset}_$suffix.mp4"; ((suffix+=1)); done
  info "Compressing with FFmpeg. Phone may heat up during processing."
  if [[ -n "$scale" ]]; then ffmpeg -hide_banner -loglevel error -i "$src" -vf "$scale" -c:v libx264 -preset medium -crf "$crf" -c:a aac -b:a 128k -movflags +faststart "$output"; else ffmpeg -hide_banner -loglevel error -i "$src" -c:v libx264 -preset medium -crf "$crf" -c:a aac -b:a 128k -movflags +faststart "$output"; fi
  rc=$?
  if (( rc == 0 )) && [[ -s "$output" ]]; then
    bytes_src=$(stat -c '%s' "$src" 2>/dev/null); bytes_out=$(stat -c '%s' "$output" 2>/dev/null)
    if [[ "$bytes_src" =~ ^[0-9]+$ && "$bytes_out" =~ ^[0-9]+$ ]] && (( bytes_src > 0 )); then savings=$((100*(bytes_src-bytes_out)/bytes_src)); printf '\nOriginal: %s\nOutput: %s\n' "$(document_file_size "$src")" "$(document_file_size "$output")"; (( savings > 0 )) && ok "About $savings% smaller." || warn "Size did not decrease."; fi
    ok "Saved: $output"; info "Original remains untouched."; command -v termux-media-scan >/dev/null 2>&1 && termux-media-scan "$output" >/dev/null 2>&1 || true; return 0
  fi
  rm -f "$output"; err "Compression failed. Original unchanged."; return 1
}
