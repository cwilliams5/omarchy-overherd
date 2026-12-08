#!/bin/bash
# The README's images from shoot.sh's full frames (2560x1600, scale 2):
# crops of the right side, where the bar icon, its panel and Omarchy's
# notifications are. Output in media/; the hero also becomes preview.png
# (the marketplace card).
set -euo pipefail
M=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$M/../.." && pwd)
RAW=${RAW:-$M/raw}
OUT=$REPO/media
crop() { magick "$RAW/$1" -crop "$2" +repage -strip "$OUT/$3"; }
crop hero.png     1100x1010+1460+0 hero.png       # the bar's right half and the panel
crop toast.png    860x215+1700+0   toast.png      # the count on the bar and the card under it
crop settings.png 830x1532+1730+56 settings.png   # the gear view, down to the panel's edge (the rest scrolls)
cp "$OUT/hero.png" "$REPO/preview.png"
command -v pngquant >/dev/null && for f in "$OUT"/hero.png "$OUT"/toast.png "$OUT"/settings.png "$REPO/preview.png"; do
  pngquant --force --skip-if-larger --quality 80-95 --output "$f" -- "$f" || true
done
ls -l "$OUT"/*.png "$REPO/preview.png"

# The jump, as a GIF (shoot.sh gif): four captioned frames, 2 s each.
if [[ -f $RAW/gif/4.png ]]; then
  C=$RAW/gif/cap; rm -rf "$C"; mkdir -p "$C"
  cap() { ~/.claude/skills/go-public/scripts/caption.sh "$RAW/gif/$1.png" "$C/0$1.png" "$2" 44 bc; }
  cap 1 "Working in another window"
  cap 2 "An agent asks: a notification, and the count on the bar"
  cap 3 "Click the icon, then the agent"
  cap 4 "Herdr opens on that agent"
  ~/.claude/skills/go-public/scripts/gif.sh "$OUT/jump.gif" "$C" 2.2 1200
  ls -l "$OUT/jump.gif"
fi
