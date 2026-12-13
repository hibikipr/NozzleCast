#!/bin/sh
# Renders the App Store creative to ../NozzleCast-<name>-<w>x<h>.png.
# Usage: sh render.sh  (needs Chromium; set CHROME to override its path)
set -e
cd "$(dirname "$0")"
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
for spec in header:3840:1646 search:3840:2560; do
  name=${spec%%:*}; rest=${spec#*:}; w=${rest%%:*}; h=${rest#*:}
  # Rendered taller than needed and cropped, so the browser's own window
  # sizing can't leave a band along the bottom.
  "$CHROME" --headless=new --no-sandbox --hide-scrollbars --allow-file-access-from-files \
    --virtual-time-budget=8000 --force-device-scale-factor=1 --window-size=$w,$((h + 400)) \
    --screenshot="$PWD/tmp-$name.png" "file://$PWD/$name.html" 2>/dev/null
  python3 -c "from PIL import Image; Image.open('tmp-$name.png').convert('RGB').crop((0,0,$w,$h)).save('../NozzleCast-$name-${w}x${h}.png')"
  rm "tmp-$name.png"
done
