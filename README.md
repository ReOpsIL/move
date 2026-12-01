# ♞ Chess Move

A tiny macOS menu-bar app that serves you chess puzzles a few times a day.

- Lives in the menu bar (no Dock icon). **Click** the knight for a puzzle, **right-click** for the menu.
- Pops up automatically N times a day within your active hours (configurable, or off).
- Make a move by dragging or clicking → instant **✓ OK / ✗ Not OK** feedback.
- Drag the panel by its header (or the grab bar) to put it anywhere; drag the bottom-right corner to resize the board. Double-click the grab bar or right-click the icon → *Move Back Under Icon* to reset.
- **Hint** gives a little more each press (the theme, then the piece, then an arrow), **Answer** (plays out the solution), **Skip**, **Close** (Esc).
- **Stockfish 19** checks your moves: if you find a different move that also wins, it's accepted and the engine takes over as your opponent. Wrong moves get an explanation ("Rd1 loses, engine −5.8").
- 6 levels (Beginner 600 → Master 2300+), 60,000 curated puzzles (10,000 per level) from the Lichess open database (CC0).
- Adjustable engine analysis strength, board themes, sounds, coordinates, launch at login, stats & streaks.

## Learning

Each of these can be switched off in **Settings → Learning**.

- **Missed puzzles come back.** A puzzle you get wrong (or need a hint for) returns after 1 day, then 3, 7 and 21 days as you solve it cleanly. Due reviews are served before new puzzles.
- **Difficulty follows you.** *Auto* level picks puzzles near your own rating, which moves after every first attempt. Pick a fixed level any time from the panel.
- **Weak themes come up more.** Accuracy is tracked per theme (fork, pin, mate in 2…) and puzzles with the themes you miss most are favoured.
- **Wrong moves are answered.** The opponent's punishing reply is played on the board (red arrow) before your move is taken back.
- **No guessing.** After a set number of wrong moves (3 by default) the answer is shown.
- **Graded help.** A clean solve, a hinted solve and a miss are counted separately; only a miss breaks your run.
- **After the puzzle:** the pattern is named, ←/→ step through the solution, **Retry** (R) starts it again without counting, and if you solved it another way the puzzle's own line is shown beside yours.
- **Daily goal and day streak** in the footer and the right-click menu.

Your history lives in `~/Library/Application Support/local.chessmove.app/history.json`.

## Build & run

Requires macOS 14+, Xcode / Swift 6 and Stockfish (`brew install stockfish`; it gets bundled into the app).

```bash
scripts/build_app.sh            # -> build/Chess Move.app
scripts/build_app.sh --install  # also copies to /Applications and launches it
```

Run tests (perft move-generation, SAN, puzzle data validity, review schedule, rating and puzzle selection):

```bash
swift test
```

## Layout

| Path | What |
| --- | --- |
| `Sources/ChessCore` | Chess rules: FEN, legal move generation, SAN (perft-verified) |
| `Sources/ChessMove/Engine` | UCI driver for Stockfish |
| `Sources/ChessMove/Model` | Puzzle session logic, puzzle store, scheduler, settings |
| `Sources/ChessMove/UI` | SwiftUI board, puzzle popover, settings |
| `Resources/puzzles.csv` | Puzzle set (`id,fen,moves,rating,themes`) |
| `Resources/make_puzzles.py` | Regenerates the puzzle set from the Lichess CSV |

Debug helper: `ChessMove --snapshot out.png [--play e2e4,hint,answer,retry,back,forward,next]` renders the UI offscreen (`PUZZLE_ID=…` picks a puzzle, `SNAPSHOT_WAIT=…` sets the seconds between actions, `CHESSMOVE_HISTORY=…` uses a separate history file).

## Credits

Puzzles: [Lichess puzzle database](https://database.lichess.org/#puzzles) (CC0). Engine: [Stockfish](https://stockfishchess.org) (GPLv3).
