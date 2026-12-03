# Overherd branding

**Picked (2026-12-02): "Herd on the scope", in the Signal palette**, in
`herdscope/`. The other options are in `alternatives/`; the comparison
sheets each round was picked from are in `alternatives/rounds/`.

## The name

- **Overheard.** Overherd listens instead of asking. Agent state reaches it
  as events the moment it changes, so nothing polls every few seconds.
- **Over the herd.** It watches the herd of coding agents from above, from
  the bar, and works whether Herdr's window is open, closed, or on another
  workspace.
- **Herdr's world.** Herdr is a herder of agents, and its plugins speak
  that language.

It is not a Herdr fork or a replacement for Herdr, and it doesn't listen to
anything but the agents' own reported state.

**Other finalists:**
- Bellhop: the bell rings and the bellhop takes you to the right room; clear,
  but no tie to agents or herds.
- Telltale: a dashboard warning lamp; a famous games company owns the word.
- Tethera: from the shepherd's counting rhyme "yan, tan, tethera"; too obscure.
- Bellwether: the belled lead sheep; a Herdr agent-management package already
  uses the name.
- Earshot: within earshot; a popular coding-agent sound-effects tool already
  uses the name.

Also considered: Hark, Tally, Blip, Switchboard, Muster, Herd, Crook, Corgi,
Udder, Shepr, Vigil and Flare were existing Omarchy plugins; Cue, Belfry,
Phosphor, Semaphore and Squawk collided with established tools.

**Avoid in later renames:** none.

## The logo

A round scope seen from above, its sweep passing over a small flock. The
blips are sheep, and the sweep has just caught one, lit in Signal coral:
the agent that needs you. Scope is the tracking half of the name (keeping
watch over the herd, listening); the sheep are the herd half. It won
because it ties the two together in one picture, it still reads as a scope
at 16 px (where the sheep become blips), and it stands on its own without
Earmark.

The scope stands for *passive sonar*: listening only. When the logo needs
explaining, say sonar, not radar, because radar sends pulses and waits for
the echo, which is polling.

The alternatives, by round:
- `alternatives/tagsignal/`: Earmark's ear tag with signal arcs. Too much
  Earmark's own mark with an addition, for a plugin that doesn't need
  Earmark.
- `alternatives/flock/`: a flock of dots, one calling out. At small sizes
  the calling mark is the generic "live broadcast" symbol.
- `alternatives/badge/`: the "o" with a notification badge. The least
  ownable; any notification tool could use it.
- `alternatives/chorus/`: a waveform of five voices, one louder. Read as
  audio software, with no link to agents or herds.
- `alternatives/sheep/`: a woolly sheep with a lit face. Just a sheep.
- `alternatives/scopehead/`: the sheep's face as the scope. The closest
  runner-up; friendlier, but the sweep vanishes at 16 px.
- `alternatives/fleecescope/`: a sheep from overhead, its fleece the scope's
  edge. The bumpy edge read as a gear or a seal.
- `alternatives/bodyscope/`: a side-view sheep whose body is the screen.
  Noise at small sizes.
- `alternatives/dropped/`: the ear (read as a question mark) and the sheep
  bell (read as a shopping bag or a kettlebell).

Palettes compared for the picked mark (`alternatives/palettes/`, sheet
`alternatives/rounds/round4-palettes.png`): Earmark pair (Verdigris), Phosphor
(green radar; Herdr's "idle" color), Amber CRT (Herdr's "working" color),
Slate + Aurora (too muted), Ink + Iris (violet), Lime scope, and Daylight (the
only light ground). Signal won: coral says "needs you".

## Voice

Plain and practical. Windows terms where they help. No hype, no emoji.
"Overherd" in sentences; the lowercase wordmark only as a logo.

Call things by Herdr's names (workspace, tab, pane, agent) and Claude's
(session). Overherd is an Omarchy plugin; the plugin itself follows the
user's Omarchy theme. This palette is for the logo, the README art and the
social preview, not the UI.

## Palette

| Role | Name | Hex |
|---|---|---|
| Background | Night | `#11161C` |
| Accent | Signal | `#FF7A66` |
| Highlight | Phosphor | `#9BE15D` |
| Text | Mist | `#E8F1EE` |
| Accent on light | Deep signal | `#C2412F` |

Contrast: text on background 15.8:1, the accent on background 7.1:1, deep
signal on white 5.1:1.

Signal sits near Herdr's red for a blocked agent on purpose (it means "needs
you"), and near Earmark's Copper, so the two read as warm relatives rather
than strangers.

## Rules for the logo

- **One color first** (`currentColor`), so it can follow a theme. The accent
  (the lit sheep and the sweep) is optional.
- **It reads at 16 px:** a scope with a sweep. The sheep only need to read at
  32 px and up.
- **Drawn as paths:** no fonts needed.
- **`build.py` regenerates everything:** `python3 branding/build.py`.

## Files

- `herdscope/`: `icon.svg` (one color), `icon-color.svg`, `wordmark.svg`,
  `wordmark-color.svg`, `lockup-light.svg` (dark ink, for light pages),
  `lockup-dark.svg` (light ink, for dark pages), `tile.svg` (the mark on a
  rounded Night square), `preview.png`.
- `alternatives/`: every other option and palette, plus `rounds/` (the
  comparison sheets) and `dropped/`.
- `build.py`: regenerates all of the above.
- `../icon.svg`: the repo's own icon (the tile), for marketplace listings and
  the README.
