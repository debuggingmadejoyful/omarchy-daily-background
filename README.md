# Daily Background for Omarchy

A new desktop background every day, fetched from **Bing**, **Wikimedia Commons**
or **NASA's Astronomy Picture of the Day**, applied through Omarchy's own
background tooling and put back after you switch themes.

It is a small Omarchy shell plugin: a background service that does the
fetching, plus an optional bar pill that shows today's picture. No keybindings,
no menu entries, no install script. Enable it and forget about it.

![Daily Background popup](preview.png)

## Install

```bash
omarchy plugin add https://github.com/debuggingmadejoyful/omarchy-daily-background --enable
```

Within a few seconds the current day's picture is downloaded and set, and a
pill appears in the right section of the bar. A notification shows the title
and credit each time a new picture arrives.

Move the pill with `omarchy bar move debuggingmadejoyful.daily-background --section center`.
If you would rather have no pill at all, see [Service only](#service-only).

To remove it: `omarchy plugin remove debuggingmadejoyful.daily-background`. Downloaded
pictures stay in `~/.local/share/omarchy-daily-background/` until you delete
that folder.

## Upgrading from 0.3

The plugin id changed from `dovijoel.daily-background` to
`debuggingmadejoyful.daily-background`. Remove the old plugin and add the new
one:

```bash
omarchy plugin remove dovijoel.daily-background
omarchy plugin add https://github.com/debuggingmadejoyful/omarchy-daily-background --enable
```

Downloaded images are kept. Settings stored under the old id, including a bar
entry, need the new id. The NASA key setting is gone.

## Sources

| `provider`  | What you get | Notes |
|-------------|--------------|-------|
| `bing`      | Bing's image of the day | `market` picks the regional edition (`en-US`, `en-GB`, `en-ZA`, `de-DE`, `ja-JP`, ...). Images are © their photographers and licensed by Microsoft for wallpaper use only; the plugin never redistributes them. |
| `wikimedia` | Wikimedia Commons picture of the day | Freely licensed; credit and licence go in the notification. Days whose picture is not a photo are skipped for the most recent day that is. |
| `nasa`      | Astronomy Picture of the Day | Read from science.nasa.gov, no API key needed. Video days fall back to the previous image. |

Switch at any time:

```bash
omarchy-shell daily-background provider wikimedia
```

## The bar pill

| Action | Result |
|--------|--------|
| left click | open the card: today's picture, title, credit, refresh / pause / open buttons, and a provider switcher |
| right click | download today's picture again |
| middle click | pause or resume |
| click the picture | open its page (Bing search, the Commons file page, or the APOD page) |

Below the buttons, a strip of thumbnails shows every day still on disk,
newest first. Click one to put it on screen; it stays until a genuinely new
day's picture arrives (or you pick another). **Older** downloads the day
before the oldest thumbnail. Bing only serves the last eight days; Wikimedia
Commons and NASA go back years.

The glyph dims while paused and spins while a download runs.

## Settings

Settings live on the plugin's entry in `~/.config/omarchy/shell.json` and
hot-reload on save. With the pill in the bar that entry is in the bar layout,
and the easiest way to change a value is:

```bash
omarchy bar set debuggingmadejoyful.daily-background provider nasa
omarchy bar set debuggingmadejoyful.daily-background market en-ZA
omarchy bar set debuggingmadejoyful.daily-background notify false --json
```

The manifest declares a settings schema, so shells with a widget settings
form show these as a form too. The full entry:

```json
{
  "bar": {
    "layout": {
      "right": [
        {
          "id": "debuggingmadejoyful.daily-background",
      "provider": "bing",
      "market": "en-US",
      "resolution": "UHD",
      "keepDays": 14,
      "checkIntervalMinutes": 30,
      "notify": true,
      "reapplyOnThemeChange": true,
      "linkIntoTheme": true,
      "paused": false
        }
      ]
    }
  }
}
```

| Key | Default | Meaning |
|-----|---------|---------|
| `provider` | `bing` | `bing`, `wikimedia` or `nasa`. (Not `source`: the bar reserves that key on a layout entry for a custom module path.) |
| `market` | `en-US` | Bing region code |
| `resolution` | `UHD` | `UHD` (3840 wide), `1920x1200` or `1920x1080`. For Wikimedia this sets the width requested. NASA always uses the full-size image. |
| `keepDays` | `14` | Downloads not fetched within this many days are deleted (a past day you fetched on purpose counts from when you fetched it) |
| `checkIntervalMinutes` | `30` | How often to look for a new day's picture. Only hits the network when today's file is missing. |
| `notify` | `true` | Show a notification with the title and credit when a new picture arrives |
| `reapplyOnThemeChange` | `true` | `omarchy theme set` resets the background to the theme's own; put the daily picture back a few seconds later |
| `linkIntoTheme` | `true` | Link each download into `~/.config/omarchy/backgrounds/<theme>/` so it shows up in the background switcher and `omarchy theme bg next` |
| `paused` | `false` | Stop fetching and re-applying without disabling the plugin |

### Service only

The service runs whether or not the pill is in the bar. To keep the daily
picture without a pill, remove the widget from the layout and put the entry
in the top-level `plugins` array instead:

```json
{
  "plugins": [
    { "id": "debuggingmadejoyful.daily-background", "provider": "bing" }
  ]
}
```

The service reads its settings from whichever of the two places holds the
entry.

## Commands

The service answers on the shell's IPC bus, so any of these can be bound to
a key in `~/.config/hypr/bindings.lua` or added to the Omarchy menu:

```bash
omarchy-shell daily-background status      # JSON: provider, current picture, last error
omarchy-shell daily-background refresh     # force a fresh download now
omarchy-shell daily-background apply       # put the daily picture back
omarchy-shell daily-background pause       # also: resume, toggle
omarchy-shell daily-background provider nasa
omarchy-shell daily-background open       # open the current picture's page
omarchy-shell daily-background history    # downloaded days, newest first
omarchy-shell daily-background select 2026-09-01   # show a downloaded day
omarchy-shell daily-background day 2026-09-01      # download a day and show it
omarchy-shell daily-background older      # the day before the oldest download
omarchy-shell daily-background today      # back to today's picture
omarchy-shell shell toggle debuggingmadejoyful.daily-background   # open or close the card
```

For example, in `bindings.lua`:

```lua
o.bind("SUPER + SHIFT + B", "Refresh daily background", "omarchy-shell daily-background refresh")
```

## Standalone use

`bin/omarchy-daily-background` is a plain bash script over `curl` and `jq` and
works without the shell plugin, for a cron job or a hook:

```bash
~/.config/omarchy/plugins/debuggingmadejoyful.daily-background/bin/omarchy-daily-background fetch --source nasa
~/.config/omarchy/plugins/debuggingmadejoyful.daily-background/bin/omarchy-daily-background fetch --source nasa --date 2026-11-30
~/.config/omarchy/plugins/debuggingmadejoyful.daily-background/bin/omarchy-daily-background history --source nasa
~/.config/omarchy/plugins/debuggingmadejoyful.daily-background/bin/omarchy-daily-background --help
```

It prints one JSON object describing the picture (`title`, `credit`, `link`,
`path`, and whether it was `fresh` and `applied`). The NASA source uses
science.nasa.gov and needs no key.

## How it works

- Every `checkIntervalMinutes` the service runs the script. If
  `~/.local/share/omarchy-daily-background/<source>/<today>.json` exists,
  nothing is downloaded.
- Otherwise the source's API is asked for today's picture (walking back up to
  three days if today's is missing or not an image), the file is downloaded,
  a metadata sidecar is written, old files are pruned, and
  `omarchy-theme-bg-set` applies it.
- The service watches `~/.local/state/omarchy/current/theme.name`; after a
  theme switch finishes its transition the daily picture is re-applied.
- Failures back off exponentially (2, 4, 8 ... minutes) up to the check
  interval, so a machine that wakes without a network catches up quietly.

## Untrusted input

The providers' replies are treated as hostile. The fetcher:

- caps every API reply at 2 MiB and every image at 64 MiB, enforced on the
  wire (a chunked or mislabelled response is cut off at the cap, not merely
  checked afterwards), with a 20 s / 120 s time limit;
- fetches images over HTTPS only, follows no redirects, and refuses any image
  URL whose host is not on the provider's own list (`bing.com`,
  `upload.wikimedia.org` / `thumb.wikimedia.org` / `commons.wikimedia.org`,
  `science.nasa.gov` / `assets.science.nasa.gov`);
- keeps a download only if `file` reports JPEG, PNG or WebP and the header
  (read with `identify -ping`, no decode) gives dimensions of at most 16384
  a side and 40 megapixels;
- removes partial or rejected files before anything else can see them;
- gives curl its URL through a config document on stdin rather than on the
  command line, and refuses any URL with characters that could break out of it.

`test/run.sh` starts a local provider that misbehaves on purpose (stalled,
chunked, gzip-encoded, redirected, oversized and absurdly large responses,
off-list hosts, non-images) and checks that every one is rejected and leaves
nothing on disk. It also serves NASA entries that are videos, missing or full
of markup. It needs python3 and ImageMagick. The
`OMARCHY_DAILY_BACKGROUND_TEST_BASE` variable it uses is the only way to
point the fetcher anywhere but the real providers.

## Requirements

`curl`, `jq`, `file` and ImageMagick's `identify`, all present on a stock
Omarchy install. Nothing under `/usr/share/omarchy` is touched.

## Licence

MIT. Pictures remain under their sources' terms: Bing images are for personal
wallpaper use, Wikimedia pictures carry their own free licence, NASA images
are public domain unless a copyright holder is credited.
