<p align="center">
  <img src="Resources/AppIcon.png" alt="Slice app icon" width="128" height="128" />
</p>

# Slice

A fast, keyboard-first native macOS time-tracking and analytics app built with **SwiftUI**, **SwiftData**, and **Swift Charts**. Zero third-party dependencies.

## Features

- **Discrete Time Slots** — Default 20-minute slices (configurable: 10 / 15 / 20 / 30 / 60 min) without losing existing data.
- **Past-Midnight Logical Days** — Days extend past `00:00` (default `08:00` → `02:00 +1`, configurable up to `06:00 +1`). Late-night slots past midnight attach to the previous logical day automatically.
- **Multiple Views over One Unified Store**:
  - **Week Grid** (`⌘1`) — Click-and-drag rectangular selection, Google Sheets-style drag-to-fill handle, keyboard shortcuts, and collapsible live weekly donut inspector.
  - **Day Focus** (`⌘2`) — Expanded single-day timeline with daily breakdown.
  - **Month Overview** (`⌘3`) — Calendar with proportional daily category bars or single-category intensity heatmap.
  - **Log Table** (`⌘4`) — Searchable, filterable flat log with edit sheet and jump-to-grid.
  - **Analytics** (`⌘5`) — Focused **Category Breakdown** (Donut or Bars) with **Date Range** presets/pickers, **Time-of-Day Range** dual slider, weekday filters, and saved filter presets.
  - **Categories** (`⌘6`) — Add, recolor (pastel presets or custom picker), assign `1`–`9` shortcuts, reorder, archive, or delete categories with instant propagation everywhere.
  - **Import / Export** (`⌘7`) — JSON backup, tidy CSV export/import, and a dedicated **Weekly Spreadsheet CSV** importer matching the Google Sheets template layout.
- **Menu Bar Companion** — Lightweight menu bar icon with an unlogged indicator dot, prev/next slot steppers, one-click category pills, note autocomplete, and "Same as previous".
- **Freeform Notes + Category-Paired Autocomplete** — Suggests past notes with their most-used category; accepting a suggestion automatically assigns its category to uncategorized slots.

## Keyboard Shortcuts (Week Grid & Day Focus)

| Key | Action |
|---|---|
| `1`–`9` | Assign matching category to selected slot(s) |
| Arrow keys / `h` `j` `k` `l` | Move selection (`Shift` + key extends selection) |
| `v` | Toggle Visual mode (movement extends selection like `Shift`) |
| `i` / `Return` / `e` | Insert mode (edit note with autocomplete) |
| `⌘D` | Fill Down (copy top selected slot to all selected slots) |
| `d` / `Delete` | Clear selected slot(s) |
| `Esc` | Exit Insert/Visual mode, or clear selection |
| `⌥⌘I` | Toggle Week / Daily Inspector |
| `⌘1`–`⌘7` | Switch sidebar view |
| `⌘,` | Open Settings (interval, day start/end, week start, menu bar) |

## Running & Building

Requires macOS 15+ and Swift 6 / Xcode 16+ (tested on macOS 26.6 / Xcode 26.6 / Swift 6.3.3).

```bash
# Run unit tests
swift test

# Run directly from terminal
swift run Slice

# Package as build/Slice.app and install to /Applications/Slice.app (--no-install to skip)
./scripts/build-app.sh
open /Applications/Slice.app
```

Data is stored locally at `~/Library/Application Support/Slice/slice.store`.

## Migrating from Google Sheets

1. Open a weekly tab (e.g., `261225-261226` or `261227-270102`) in Google Sheets.
2. Export via **File → Download → Comma Separated Values (.csv)**.
3. In Slice, open **Import / Export** (`⌘7`) → **Choose Sheet CSV...** — Slice auto-detects the week start date from filenames like `261227-270102.csv`, detects the interval and categories (including custom ones like `social`), previews the entries, and imports them cleanly.

## License

MIT — see [LICENSE](LICENSE).
