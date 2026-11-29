#!/bin/bash
# Tests moving user data into and out of portable mode with the packaged Linux build.
# Run: xvfb-run -a bash test/portable.sh   (after: npx electron-builder --linux dir)
set -e
APP=dist/linux-unpacked/voxlab
PORT="dist/linux-unpacked/VoxLab Data"
H=$(mktemp -d); DEF="$H/.config/VoxLab"
run() { HOME=$H $APP --no-sandbox >/dev/null 2>&1 & P=$!; sleep 7; kill $P; wait $P 2>/dev/null || true; sleep 1; }
rm -rf "$PORT"
run                                                    # first start: data in the standard folder
[ -d "$DEF/Local Storage" ] || { echo "FAIL: no data in standard folder"; exit 1; }
echo marker > "$DEF/Local Storage/voxlab-test-marker"
echo '{"to":"portable"}' > "$DEF/move-data.json"
run                                                    # moves to portable
[ -f "$PORT/Local Storage/voxlab-test-marker" ] || { echo "FAIL: data not moved next to the app"; exit 1; }
[ ! -e "$DEF/Local Storage/voxlab-test-marker" ] || { echo "FAIL: a copy stayed in the standard folder"; exit 1; }
echo '{"to":"default"}' > "$DEF/move-data.json"
run                                                    # moves back
[ -f "$DEF/Local Storage/voxlab-test-marker" ] || { echo "FAIL: data not moved back"; exit 1; }
[ ! -e "$PORT" ] || { echo "FAIL: portable folder left behind"; exit 1; }
rm -rf "$H"
echo "PORTABLE OK: data moved both ways, no copies left behind"
