#!/bin/sh
# Fake yt-dlp for Nexus tests (test code, never a real engine). It downloads nothing.
# Behaviour is chosen by control files placed next to this script by the test:
#   version, help.txt          answers for --version / --help
#   info.json                  printed for -J
#   stderr.txt, exit-code      printed to stderr / exit status (for -J and mode "fail")
#   mode                       ok (default) | fail | hang | stubborn | outside
#   formats                    lines "<format_id> <ext> <source file>" copied to the -P home: folder
#   stderr-without-cookies.txt / stderr-with-cookies.txt   fail (exit 1) only without / with --cookies
# Every run records its argv (argv.<pid>), environment (env.<pid>), open fds (fds.<pid>) and the
# cookie file it was given (cookies-seen.<pid>, cookies-mode.<pid>).
DIR=$(cd "$(dirname "$0")" && pwd)
printf '%s\n' "$@" > "$DIR/argv.$$"
for a in "$@"; do
  case "$a" in
    --version) cat "$DIR/version" 2>/dev/null || echo 2026.10.26; exit 0 ;;
    --help) cat "$DIR/help.txt"; exit 0 ;;
    --list-impersonate-targets) echo "Chrome-131    Macos-14    curl_cffi"; exit 0 ;;
  esac
done
/usr/bin/env > "$DIR/env.$$"
/bin/ls /dev/fd > "$DIR/fds.$$" 2>/dev/null
HOME_DIR=""; TEMP_DIR=""; COOKIES=""; prev=""; JSON=0
for a in "$@"; do
  case "$prev" in
    -P) case "$a" in home:*) HOME_DIR="${a#home:}" ;; temp:*) TEMP_DIR="${a#temp:}" ;; esac ;;
    --cookies) COOKIES="$a" ;;
  esac
  [ "$a" = "-J" ] && JSON=1
  prev="$a"
done
if [ -n "$COOKIES" ]; then
  /bin/cp "$COOKIES" "$DIR/cookies-seen.$$"
  /bin/ls -l "$COOKIES" | /usr/bin/cut -c1-10 > "$DIR/cookies-mode.$$"
fi
if [ -z "$COOKIES" ] && [ -f "$DIR/stderr-without-cookies.txt" ]; then cat "$DIR/stderr-without-cookies.txt" >&2; exit 1; fi
if [ -n "$COOKIES" ] && [ -f "$DIR/stderr-with-cookies.txt" ]; then cat "$DIR/stderr-with-cookies.txt" >&2; exit 1; fi
MODE=$(cat "$DIR/mode" 2>/dev/null || echo ok)
[ -f "$DIR/stderr.txt" ] && cat "$DIR/stderr.txt" >&2
if [ $JSON = 1 ]; then
  [ -f "$DIR/exit-code" ] && exit "$(cat "$DIR/exit-code")"
  cat "$DIR/info.json"
  exit 0
fi
case "$MODE" in
  fail) exit "$(cat "$DIR/exit-code" 2>/dev/null || echo 1)" ;;
  hang|stubborn)
    if [ "$MODE" = stubborn ]; then trap '' INT TERM; else trap 'echo int > "$DIR/sigint"; exit 130' INT; fi
    /bin/mkdir -p "$TEMP_DIR"
    printf 'partial-bytes' > "$TEMP_DIR/nexus.137.mp4.part"
    echo "NXP|137|downloading|13|100|NA|1.0|NA|NA|NA"
    /bin/sleep 1000 &
    echo $! > "$DIR/grandchild.pid"
    while :; do /bin/sleep 0.1; done ;;
  outside)
    printf 'evil' > "$DIR/evil.mp4"
    printf 'NXF|"%s"\n' "$DIR/evil.mp4"
    exit 0 ;;
esac
/bin/mkdir -p "$HOME_DIR" "$TEMP_DIR"
while read -r id ext src; do
  [ -z "$id" ] && continue
  size=$(/usr/bin/wc -c < "$src" | /usr/bin/tr -d ' ')
  echo "NXP|$id|downloading|0|$size|NA|NA|NA|NA|NA"
  echo "noise line that is not machine readable"
  echo "NXP|$id|downloading|$((size / 2))|$size|NA|1000.5|3|NA|NA"
  /bin/cp "$src" "$HOME_DIR/nexus.$id.$ext"
  echo "NXP|$id|finished|$size|$size|NA|NA|0|NA|NA"
  printf 'NXF|"%s"\n' "$HOME_DIR/nexus.$id.$ext"
done < "$DIR/formats"
exit 0
