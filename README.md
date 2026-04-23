# Wordos

A Wordle-style word game for **MSDOS**, written in 8086 assembly.

![Wordos in action](assets/wordos.gif)

Six guesses to pin down a hidden five-letter word. Each submitted guess
colours its tiles the usual way — green (letter in the right spot),
yellow (letter in the word, wrong spot), grey (letter not in the word) —
with standard Wordle duplicate-letter handling.

Renders big, rounded VGA tile glyphs by replacing the text-mode font at
runtime: each letter is one 32×32 tile built out of 8 VGA 8×16 glyph
slots arranged 4-wide by 2-tall, so the grid is just 30 sets of 8
character codes in VRAM.

---

## Building / running

Requires [`agent86`](./manual.md) (the local two-pass 8086 assembler + JIT
emulator) in the repository root. Python 3 with Pillow is only needed if
you regenerate the font or word-list include files.

```bash
# Assemble and run
./agent86 wordos.asm --build_run

# Assemble only (produces wordos.com + wordos.dbg)
./agent86 wordos.asm

# Run a pre-compiled build
./agent86 wordos.com --run
```

To drive it from scripted input (handy for testing), use `--events`:

```bash
./agent86 wordos.asm --build_run --events '[{"keys":" APPLE\rBREAD\r"}]'
```

---

## Controls

| Key              | Action                            |
| ---------------- | --------------------------------- |
| A–Z              | Type a letter                     |
| Backspace        | Delete the last letter            |
| Enter            | Submit guess (only with 5 letters)|
| Any key on title | Start the game                    |
| Esc              | Quit from the title screen        |

---

## How the custom font works

The fun bit. On startup, Wordos replaces the VGA text font with its own
4096-byte blob so that each of 26 "big letters" occupies 8 VGA font
slots. At render time, one big letter is just eight `MOV ES:[DI], AX`
writes to VRAM — no graphics mode needed.

**Char-code layout** (see `big_font.inc`):

| Range         | Contents                                              |
| ------------- | ----------------------------------------------------- |
| `00h..CFh`    | 26 big letters × 8 glyphs each (4-wide × 2-tall)      |
| `D0h..E9h`    | Small uppercase A..Z (DejaVu Sans Mono at 15 pt)      |
| `EAh..F3h`    | Small digits 0..9                                     |
| `F4h`         | Space (guaranteed blank)                              |
| `F5h..F6h`    | Horizontal top/bottom borders (empty-tile construction) |
| `F7h..FFh`    | Reserved / zero                                       |

For big letter `L` with glyph `g`, the char code is
`(L - 'A') * 8 + g`. Empty tiles reuse big-I's corner glyphs
(`40h/43h/44h/47h`) plus the two horizontal-border glyphs.

**VGA setup we do at startup**:

1. Program sequencer + graphics controller to expose font RAM at
   `A0000h` and `REP MOVSB` the 8192-byte font blob in (one per slot,
   16 bytes glyph + 16 bytes pad per VGA convention).
2. Attribute Controller register 0x10: clear bit 2 (Line Graphics
   Enable) so big-Y/Z glyphs don't smear into the 9th column, and
   clear bit 3 (Blink) so we can use `bg=8` (dark grey) for the grey
   tile state.
3. Sequencer register 0x01 bit 0: switch to 8-dot wide cells so
   adjacent glyphs inside a tile abut with no gap.
4. Hide the hardware cursor.

On exit, `INT 10h AH=00h AL=03h` reloads the ROM font and we explicitly
restore the default cursor shape + position.

---

## Animation

The title screen bounces the word WORDOS on a 4-frame cycle at
approximately 500 ms per frame:

```
frame 0   flat, all green
frame 1   W R O up (row 7) yellow;   O D S down (row 9) green
frame 2   flat, all green
frame 3   W R O down (row 9) green;  O D S up (row 7) yellow
```

Timing uses **vertical retrace counting** (port 3DAh bit 3) rather than
the DOS clock — 35 retraces ≈ 500 ms in 70 Hz VGA text mode, frame-locked
regardless of the clock's granularity.

---

## File layout

```
wordos.asm              main source
big_letters_font.png    source image for the 26 big-letter glyphs (832x32)
words.txt               5757 five-letter English words (CRLF)
gen_font.py             PNG + DejaVu Sans Mono -> big_font.inc
gen_words.py            words.txt -> words.inc
big_font.inc            generated: 8192-byte VGA font blob
words.inc               generated: NUM_WORDS + flat 5-byte-per-word table
manual.md               agent86 reference
agent86                 assembler + JIT emulator binary
```

Regenerate the two `.inc` files after changing either `words.txt` or the
font PNG:

```bash
python3 gen_font.py
python3 gen_words.py
```

---

## Implementation notes

- **Random answer** is picked by mixing hours/minutes/seconds/centis from
  `INT 21h AH=2Ch` and taking `% NUM_WORDS`, then copying 5 bytes from
  `words_table` into `answer` (ES = DS for the MOVSB — this caught us
  once).
- **Grading** is the standard two-pass Wordle scan: pass 1 marks greens
  and consumes those answer positions; pass 2 walks each non-green
  position looking for an unused answer slot for yellow. Handles
  duplicate letters correctly (e.g. guessing `APPLE` against `HELLO`
  yields grey-grey-grey-green-yellow).
- **Big-text drawing** (`draw_big_text`) skips non-letter characters by
  advancing the column without drawing, so strings like `"YOU WIN"` with
  an embedded space work naturally.
- **agent86 quirks:** `IN`/`OUT` are no-ops in the emulator, so the VGA
  font load, AC-register writes, and retrace polling are visible only on
  real hardware. agent86's `cursor_hidden` flag and `VRAMOUT`'s `ATTRS`
  output were how we confirmed behaviour that didn't show up in the plain
  screen dump.

---

## Why "Wordos" not "Wordle"

Because we're not ripping off the Wordle brand.
