#!/bin/bash
# Runs the real pause/resume path against a silent test player that can misbehave.
# Quit Sidechain and stop any music first: both would get in the way.
#   scripts/live-test.sh "<mic name>" [scenario ...]
# Opens the mic for 2 s per scenario; no audio is kept.
set -euo pipefail
cd "$(dirname "$0")/.."

MIC=${1:?mic name, e.g. \"MacBook Pro Microphone\"}; shift
ALL=(tap normal late-rate slow retry-pause no-pause retry-play no-play late-pause quits nothing user-paused quick-stops)
[ $# -gt 0 ] || set -- "${ALL[@]}"

if pgrep -x Sidechain >/dev/null; then echo "Quit Sidechain first."; exit 1; fi

OUT=.build/live-test; APP="$OUT/SidechainTestPlayer.app"
mkdir -p "$APP/Contents/MacOS"
swift build --product SidechainCLI 2>&1 | tail -1
swiftc -O Tools/micprobe.swift -o "$OUT/micprobe"
swiftc -O Tools/testplayer.swift -o "$APP/Contents/MacOS/testplayer"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.sudoluko.sidechain.testplayer</string>
<key>CFBundleName</key><string>SidechainTestPlayer</string>
<key>CFBundleExecutable</key><string>testplayer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign -s - --force "$APP" 2>/dev/null

CLI_PID=
cleanup() {
    [ -z "$CLI_PID" ] || kill "$CLI_PID" 2>/dev/null || true
    pkill -f "$OUT/SidechainTestPlayer.app/Contents/MacOS/testplayer" 2>/dev/null || true
}
trap cleanup EXIT

failed=0
for name in "$@"; do
    # What the session record must contain.
    options=(); want=()
    case $name in
        tap)         options=(--speakers) ;; # no mic use, so there must be no record
        normal)      want=('"pauseCheck":"confirmed"' '"resumeCheck":"confirmed"') ;;
        late-rate)   options=(--late-rate 0.9); want=('"pauseCheck":"confirmed"' '"resumeCheck":"confirmed"') ;;
        slow)        options=(--delay 0.3); want=('"pauseCheck":"confirmed"' '"resumeCheck":"confirmed"') ;;
        retry-pause) options=(--ignore-pause 1); want=('"pauseCheck":"confirmedOnRetry"' '"resumeCheck":"confirmed"') ;;
        no-pause)    options=(--ignore-pause 99); want=('"pauseCheck":"unconfirmed"' '"resume":"alreadyPlaying"') ;;
        retry-play)  options=(--ignore-play 1); want=('"pauseCheck":"confirmed"' '"resumeCheck":"confirmedOnRetry"') ;;
        no-play)     options=(--ignore-play 99); want=('"pauseCheck":"confirmed"' '"resumeCheck":"unconfirmed"') ;;
        late-pause)  options=(--delay 1.8); want=('"pauseCheck":"unconfirmed"' '"resume":"resumed"') ;;
        quits)       options=(--quit-on-pause); want=('"pauseCheck":"confirmed"' '"resume":"(noPlayer|otherPlayer)"') ;;
        nothing)     want=('"pause":"(noPlayer|notPlaying)"') ;;
        user-paused) options=(--user-pause 0.7); want=('"pause":"notPlaying"') ;;
        quick-stops) want=('"resumeCheck":"confirmed') ;; # and the music must be on at the end
        *) echo "unknown scenario: $name"; exit 1 ;;
    esac
    history="$PWD/$OUT/$name.jsonl"; player="$PWD/$OUT/$name.player.log"
    rm -f "$history" "$player"; touch "$history" "$player"

    .build/debug/SidechainCLI --act --history "$history" > "$OUT/$name.cli.log" & CLI_PID=$!; disown
    if [ "$name" != nothing ]; then
        open -g -n --stdout "$player" "$APP" --args 60 ${options[@]+"${options[@]}"}
        for _ in $(seq 40); do grep -q PLAYING "$player" && break; sleep 0.25; done
    fi
    if [ "$name" = tap ]; then
        # Music on the Mac's speakers makes Siri's listener tap the sound output.
        sleep 4
    elif [ "$name" = quick-stops ]; then
        # Gaps on both sides of the 1 s release wait, and around the moment of the resume.
        sleep 1.5
        for gap in 0.3 0.9 1.1 1.3 2.5; do
            "$OUT/micprobe" open "$MIC" 1 >/dev/null
            sleep "$gap"
        done
        "$OUT/micprobe" open "$MIC" 1 >/dev/null
        sleep 5
    else
        sleep 1.5
        "$OUT/micprobe" open "$MIC" 2 >/dev/null
        for _ in $(seq 40); do [ -s "$history" ] && break; sleep 0.25; done
    fi
    cleanup; CLI_PID=

    result=ok
    if [ "$name" = tap ] && grep -q "got pause" "$player"; then result="FAIL (paused without mic use)"; fi
    if [ "$name" = user-paused ] && grep -q "got play" "$player"; then result="FAIL (started music it did not pause)"; fi
    if [ "$name" = quick-stops ] && [ "$(grep -E 'PLAYING|PAUSED' "$player" | tail -1 | cut -d' ' -f2)" != PLAYING ]; then
        result="FAIL (music left paused)"
    fi
    for text in ${want[@]+"${want[@]}"}; do grep -qE "$text" "$history" || result="FAIL (no $text)"; done
    [ "$result" = ok ] || failed=1
    echo "$name: $result"
    sed -E 's/.*"session":(\{.*\}),"time".*/    \1/' "$history"
    sleep 0.5
done
exit $failed
