; Wordos - a word game for MSDOS.
; Pick a random 5-letter answer, then guess it in 6 tries. On each Enter,
; tiles colour green (right letter, right spot), yellow (right letter,
; wrong spot), or dark grey (not in the word). Game ends on correct guess
; or 6 misses.

SCREEN CGA80

ORG 100h

; ==== Grid geometry ====
; Tile = 4 cols x 2 rows. 5 tiles across with a 1-col gap between tiles,
; 6 tiles down with a 1-row gap between. Block is 24 x 17, centered in 80x25.
GRID_LEFT    EQU 28        ; = (80 - 24) / 2
GRID_TOP     EQU 4         ; = (25 - 17) / 2
TILE_STEP_X  EQU 5         ; 4 tile cols + 1 gap col
TILE_STEP_Y  EQU 3         ; 2 tile rows + 1 gap row

; ==== Tile attributes ====
; Intensity-bg (blink disabled) gives us 16 bg colours. Fg = 0Fh bright white.
DEFAULT_ATTR EQU 00Fh      ; white on black (typed-but-not-submitted)
GREEN_ATTR   EQU 02Fh      ; white on green  (letter + position correct)
YELLOW_ATTR  EQU 06Fh      ; white on brown  (letter correct, wrong spot)
GRAY_ATTR    EQU 08Fh      ; white on dk.grey (letter not in word)

; ==== Game state values ====
STATE_PLAYING EQU 0
STATE_WON     EQU 1
STATE_LOST    EQU 2

start:
    CALL load_vga_font
    CALL configure_ac
    CALL set_8_dot_mode
    CALL hide_cursor
    CALL show_title
    JE .exit                        ; ESC on title -> quit
    CALL clear_screen
    CALL draw_empty_grid
    CALL pick_answer
    CALL game_loop
    CALL show_end
.exit:
    CALL restore_video
    INT 20h

; ---- load_vga_font ----
; Program sequencer + graphics controller for font-plane access,
; REP MOVSB the 8192-byte font_table_data into A000:0000, restore
; chipset back to text-mode settings.
; IN/OUT are no-ops in agent86 but correct on real VGA.
load_vga_font PROC
    ; Sequencer: select plane 2 only, sequential access
    MOV DX, 3C4h
    MOV AX, 0402h           ; idx 02 (map mask) = 04 (plane 2)
    OUT DX, AX
    MOV AX, 0704h           ; idx 04 (mem mode) = 07 (ext, seq)
    OUT DX, AX

    ; Graphics controller: read plane 2, map at A0000h
    MOV DX, 3CEh
    MOV AX, 0204h           ; idx 04 (read plane) = 02
    OUT DX, AX
    MOV AX, 0005h           ; idx 05 (mode) = 00
    OUT DX, AX
    MOV AX, 0006h           ; idx 06 (misc) = 04 (A0000, odd/even off)
    OUT DX, AX

    ; Single REP MOVSB of the full 8192-byte table.
    MOV AX, 0A000h
    MOV ES, AX
    XOR DI, DI
    MOV SI, font_table_data
    MOV CX, FONT_TABLE_BYTES
    CLD
    REP MOVSB

    ; Restore sequencer for text mode
    MOV DX, 3C4h
    MOV AX, 0302h           ; map mask = all planes
    OUT DX, AX
    MOV AX, 0304h           ; mem mode = odd/even (text)
    OUT DX, AX

    ; Restore graphics controller for text mode
    MOV DX, 3CEh
    MOV AX, 0004h           ; read plane 0
    OUT DX, AX
    MOV AX, 1005h           ; mode: odd/even on
    OUT DX, AX
    MOV AX, 0E06h           ; misc: map B8000, text mode
    OUT DX, AX
    RET
load_vga_font ENDP

; ---- configure_ac ----
; Attribute Controller register 0x10, clear:
;   bit 2 (Line Graphics Enable) - no 9th-column repeat for C0h..DFh so
;         our big Y and big Z glyphs don't smear rightward.
;   bit 3 (Blink Enable)         - reinterpret attr bit 7 as background
;         intensity so we get 16 bg colours (needed for bg=8 dark grey).
configure_ac PROC
    MOV DX, 3DAh
    IN  AL, DX              ; read input status 1 -> AC flip-flop = index
    MOV DX, 3C0h
    MOV AL, 30h             ; 10h | 20h : index 10h, keep video on
    OUT DX, AL
    INC DX                  ; 3C1h = AC data read
    IN  AL, DX
    AND AL, 0F3h            ; clear bits 2 and 3
    DEC DX                  ; 3C0h = AC data write
    OUT DX, AL
    RET
configure_ac ENDP

; ---- hide_cursor ----
; Hide the hardware text cursor via INT 10h AH=01h. Bit 5 of CH set
; tells the BIOS to stop painting the cursor. Restored on exit by
; restore_video, which triggers a mode-set.
hide_cursor PROC
    MOV AH, 01h
    MOV CX, 2000h                   ; CH=20h (bit 5 = hide), CL=0
    INT 10h
    RET
hide_cursor ENDP

; ---- restore_video ----
; Undo everything mode-set did on startup: reload the BIOS 8x16 ROM font,
; restore blink/intensity and 9-dot defaults, reset the hardware cursor,
; and clear the screen. We do this on program exit so DOS returns to a
; clean prompt.
restore_video PROC
    MOV AX, 0003h                   ; AH=00 set mode, AL=03 (80x25 colour text)
    INT 10h
    MOV AH, 01h                     ; show cursor with default 8x16 shape
    MOV CX, 0D0Eh                   ; CH=0Dh start scan, CL=0Eh end scan
    INT 10h
    MOV AH, 02h                     ; set cursor position
    MOV BH, 00h                     ; page 0
    XOR DX, DX                      ; row 0, col 0
    INT 10h
    RET
restore_video ENDP

; ---- set_8_dot_mode ----
; Switch VGA text to 8-dot-wide cells (Sequencer reg 01h bit 0 = 1), so
; glyphs in adjacent cells abut with no gap. Lowers effective horizontal
; resolution to 640 pixels (80 cols * 8) but keeps our big letters whole.
set_8_dot_mode PROC
    MOV DX, 3C4h
    MOV AX, 0101h           ; idx 01h (clocking mode) = 01h (8-dot, 80-col)
    OUT DX, AX
    RET
set_8_dot_mode ENDP

; ---- clear_screen ----
; Fill 80x25 with the blank space glyph (STD_SPACE_CODE, guaranteed empty
; in our font) + bright-white-on-black attr.
clear_screen PROC
    MOV AX, 0B800h
    MOV ES, AX
    XOR DI, DI
    MOV AX, (0Fh << 8) | STD_SPACE_CODE
    MOV CX, 80 * 25
    CLD
    REP STOSW
    RET
clear_screen ENDP

; ---- draw_tile ----
; Write one 4x2 tile to the CGA framebuffer.
; In:   AH = attribute byte (fg/bg)
;       DH = screen row (top of tile), DL = screen col (left of tile)
;       SI = pointer to 8 bytes of glyph codes in reading order
;       ES = B800h
; Out:  DI = past last cell, SI advanced by 8, AL clobbered
draw_tile PROC
    ; DI = ((DH * 80) + DL) * 2
    PUSH AX                 ; save AH (attr)
    MOV AL, DH
    MOV BL, 80
    MUL BL                  ; AX = DH * 80
    XOR BH, BH
    MOV BL, DL
    ADD AX, BX
    SHL AX, 1
    MOV DI, AX
    POP AX                  ; restore AH

    ; Top row
    LODSB
    MOV ES:[DI], AX
    LODSB
    MOV ES:[DI+2], AX
    LODSB
    MOV ES:[DI+4], AX
    LODSB
    MOV ES:[DI+6], AX
    ; Bottom row (one screen row down = 160 bytes in VRAM)
    ADD DI, 160
    LODSB
    MOV ES:[DI], AX
    LODSB
    MOV ES:[DI+2], AX
    LODSB
    MOV ES:[DI+4], AX
    LODSB
    MOV ES:[DI+6], AX
    RET
draw_tile ENDP

; ---- draw_empty_grid ----
; Draw 6 x 5 empty tiles (border-only) using empty_tile_codes.
draw_empty_grid PROC
    MOV AX, 0B800h
    MOV ES, AX
    CLD
    XOR CH, CH              ; CH = tile row 0..5
.row_loop:
    XOR CL, CL              ; CL = tile col 0..4
.col_loop:
    ; Compute screen row = GRID_TOP + CH * TILE_STEP_Y
    MOV AL, CH
    MOV BL, TILE_STEP_Y
    MUL BL
    ADD AL, GRID_TOP
    MOV DH, AL

    ; Compute screen col = GRID_LEFT + CL * TILE_STEP_X
    MOV AL, CL
    MOV BL, TILE_STEP_X
    MUL BL
    ADD AL, GRID_LEFT
    MOV DL, AL

    MOV AH, 0Fh             ; bright white on black (no bg color yet)
    MOV SI, empty_tile_codes
    PUSH CX
    CALL draw_tile
    POP CX

    INC CL
    CMP CL, 5
    JB .col_loop

    INC CH
    CMP CH, 6
    JB .row_loop
    RET
draw_empty_grid ENDP

; ---- grid_to_screen ----
; Convert tile (CH=row, CL=col) to screen (DH=row, DL=col).
; Preserves AX, CX. Clobbers BX.
grid_to_screen PROC
    PUSH AX
    MOV AL, CH
    MOV BL, TILE_STEP_Y
    MUL BL
    ADD AL, GRID_TOP
    MOV DH, AL
    MOV AL, CL
    MOV BL, TILE_STEP_X
    MUL BL
    ADD AL, GRID_LEFT
    MOV DL, AL
    POP AX
    RET
grid_to_screen ENDP

; ---- draw_big_at_screen ----
; Draw a big letter at raw screen position (DH, DL). 4 cells wide x 2 rows.
; In: AL = uppercase letter 'A'..'Z'
;     AH = attribute byte (fg/bg)
;     DH = screen row, DL = screen col
draw_big_at_screen PROC
    PUSH AX                     ; save letter + attr
    PUSH BX                     ; preserve caller's BX (BH often holds the attr)
    MOV AX, 0B800h
    MOV ES, AX

    ; Compute VRAM offset for top-left cell = (DH*80 + DL) * 2
    MOV AL, DH
    MOV BL, 80
    MUL BL
    XOR BH, BH
    MOV BL, DL
    ADD AX, BX
    SHL AX, 1
    MOV DI, AX
    POP BX                      ; restore BX (BH)
    POP AX                      ; restore letter (AL) + attr (AH)

    ; Convert letter -> base code: (AL - 'A') * 8
    SUB AL, 'A'
    SHL AL, 1
    SHL AL, 1
    SHL AL, 1

    MOV ES:[DI], AX
    INC AL
    MOV ES:[DI+2], AX
    INC AL
    MOV ES:[DI+4], AX
    INC AL
    MOV ES:[DI+6], AX
    INC AL
    ADD DI, 160
    MOV ES:[DI], AX
    INC AL
    MOV ES:[DI+2], AX
    INC AL
    MOV ES:[DI+4], AX
    INC AL
    MOV ES:[DI+6], AX
    RET
draw_big_at_screen ENDP

; ---- draw_letter_at_grid ----
; Draw a big letter in tile (CH, CL). Thin wrapper over draw_big_at_screen.
; In: AL = letter, AH = attr, CH = grid row, CL = grid col.
draw_letter_at_grid PROC
    CALL grid_to_screen         ; preserves AX, sets DH/DL
    CALL draw_big_at_screen
    RET
draw_letter_at_grid ENDP

; ---- draw_big_text ----
; Draw a null-terminated uppercase string as big letters, advancing DL
; by 4 per char.
; In: DH, DL = top-left screen pos of the first letter
;     BH = attribute byte
;     SI = ptr to null-terminated ASCII (A-Z only; others skipped)
draw_big_text PROC
.loop:
    MOV AH, BH                  ; attr (BH survives, AH is clobbered by LODSB)
    LODSB
    OR AL, AL
    JZ .done
    CMP AL, 'A'
    JB .skip                    ; non-letter -> advance, leave cells as-is (blank)
    CMP AL, 'Z'
    JA .skip
    CALL draw_big_at_screen
.skip:
    ADD DL, 5                   ; 4 cols of letter + 1 col visual gap
    JMP .loop
.done:
    RET
draw_big_text ENDP

; ---- ascii_to_small ----
; Translate one ASCII character to our font code (0xD0..0xF4).
; In:  AL = ASCII byte
; Out: AL = font code
ascii_to_small PROC
    CMP AL, 'A'
    JB .try_digit
    CMP AL, 'Z'
    JA .try_lower
    SUB AL, 'A'
    ADD AL, STD_A_CODE
    RET
.try_lower:
    CMP AL, 'a'
    JB .blank
    CMP AL, 'z'
    JA .blank
    SUB AL, 'a'
    ADD AL, STD_A_CODE
    RET
.try_digit:
    CMP AL, '0'
    JB .blank
    CMP AL, '9'
    JA .blank
    SUB AL, '0'
    ADD AL, STD_0_CODE
    RET
.blank:
    MOV AL, STD_SPACE_CODE
    RET
ascii_to_small ENDP

; ---- draw_small_text ----
; Draw a null-terminated ASCII string using small glyphs, 1 cell per char.
; In: DH, DL = screen pos of first char
;     BH = attribute byte
;     SI = ptr to null-term ASCII
draw_small_text PROC
    MOV AX, 0B800h
    MOV ES, AX
    MOV AL, DH
    PUSH BX                     ; save attr in BH
    MOV BL, 80
    MUL BL
    XOR BH, BH
    MOV BL, DL
    ADD AX, BX
    SHL AX, 1
    MOV DI, AX
    POP BX                      ; restore BH = attr
.loop:
    LODSB
    OR AL, AL
    JZ .done
    CALL ascii_to_small
    MOV AH, BH
    MOV ES:[DI], AX
    ADD DI, 2
    JMP .loop
.done:
    RET
draw_small_text ENDP

; ---- draw_small_text_n ----
; Like draw_small_text but reads exactly CX bytes (no null terminator).
draw_small_text_n PROC
    MOV AX, 0B800h
    MOV ES, AX
    MOV AL, DH
    PUSH BX
    PUSH CX
    MOV BL, 80
    MUL BL
    XOR BH, BH
    MOV BL, DL
    ADD AX, BX
    SHL AX, 1
    MOV DI, AX
    POP CX
    POP BX
.loop:
    LODSB
    CALL ascii_to_small
    MOV AH, BH
    MOV ES:[DI], AX
    ADD DI, 2
    LOOP .loop
    RET
draw_small_text_n ENDP

; ---- draw_empty_at_grid ----
; Draw an empty tile in tile (CH, CL).
draw_empty_at_grid PROC
    MOV AX, 0B800h
    MOV ES, AX
    CALL grid_to_screen
    MOV AH, 0Fh
    MOV SI, empty_tile_codes
    CALL draw_tile
    RET
draw_empty_at_grid ENDP

; ---- put_letter ----
; Place a typed letter at (current_row, current_col) and advance.
; In: AL = uppercase letter 'A'..'Z'
; No-op if the current row is already full.
put_letter PROC
    MOV BL, [current_col]
    CMP BL, 5
    JAE .done
    ; Store in guess_letters[col] for later grading
    XOR BH, BH
    MOV [BX + guess_letters], AL
    MOV CH, [current_row]
    MOV CL, BL
    MOV AH, DEFAULT_ATTR
    CALL draw_letter_at_grid
    INC BYTE [current_col]
.done:
    RET
put_letter ENDP

; ---- backspace ----
; Remove the last typed letter (if any).
backspace PROC
    MOV BL, [current_col]
    OR BL, BL
    JZ .done
    DEC BYTE [current_col]
    DEC BL
    MOV CH, [current_row]
    MOV CL, BL
    CALL draw_empty_at_grid
.done:
    RET
backspace ENDP

; ---- submit_guess ----
; On Enter: grade the guess, recolour the row, update game_state.
; No-op if the row isn't full.
submit_guess PROC
    CMP BYTE [current_col], 5
    JNE .done
    CALL grade_guess
    CALL redraw_row
    CALL check_win                  ; AL = 1 if all green, else 0
    CMP AL, 1
    JNE .not_won
    MOV BYTE [game_state], STATE_WON
    RET
.not_won:
    INC BYTE [current_row]
    MOV BYTE [current_col], 0
    CMP BYTE [current_row], 6
    JB .done
    MOV BYTE [game_state], STATE_LOST
.done:
    RET
submit_guess ENDP

; ---- grade_guess ----
; Fill marks[0..4] with 0 (grey), 1 (yellow), 2 (green) per Wordle rules
; (handles duplicate letters correctly with a two-pass scan).
; Uses answer_used[0..4] as a scratch consumption map.
grade_guess PROC
    ; Pass 1: mark greens (guess[i] == answer[i])
    XOR BX, BX
.p1:
    MOV BYTE [BX + marks], 0
    MOV BYTE [BX + answer_used], 0
    MOV AL, [BX + guess_letters]
    CMP AL, [BX + answer]
    JNE .p1_next
    MOV BYTE [BX + marks], 2
    MOV BYTE [BX + answer_used], 1
.p1_next:
    INC BX
    CMP BX, 5
    JB .p1

    ; Pass 2: for each non-green i, find first unused j where guess[i]==answer[j]
    XOR BX, BX
.p2_i:
    CMP BYTE [BX + marks], 2
    JE .p2_i_next
    MOV AL, [BX + guess_letters]
    XOR SI, SI
.p2_j:
    CMP BYTE [SI + answer_used], 1
    JE .p2_j_next
    CMP AL, [SI + answer]
    JNE .p2_j_next
    MOV BYTE [BX + marks], 1
    MOV BYTE [SI + answer_used], 1
    JMP .p2_i_next
.p2_j_next:
    INC SI
    CMP SI, 5
    JB .p2_j
.p2_i_next:
    INC BX
    CMP BX, 5
    JB .p2_i
    RET
grade_guess ENDP

; ---- redraw_row ----
; Redraw tiles in the current row using guess_letters + marks,
; attr looked up from attr_table[mark].
redraw_row PROC
    XOR BX, BX
.loop:
    ; AH = attr_table[marks[BX]]
    MOV AL, [BX + marks]
    XOR AH, AH
    MOV DI, AX
    MOV AH, [DI + attr_table]
    ; AL = letter
    MOV AL, [BX + guess_letters]
    MOV CH, [current_row]
    MOV CL, BL
    PUSH BX
    CALL draw_letter_at_grid
    POP BX
    INC BX
    CMP BX, 5
    JB .loop
    RET
redraw_row ENDP

; ---- check_win ----
; Return AL=1 if all five marks are green (win), else AL=0.
check_win PROC
    XOR BX, BX
.loop:
    CMP BYTE [BX + marks], 2
    JNE .no
    INC BX
    CMP BX, 5
    JB .loop
    MOV AL, 1
    RET
.no:
    XOR AL, AL
    RET
check_win ENDP

; ---- pick_answer ----
; Seed from INT 21h AH=2Ch time and copy words_table[seed % NUM_WORDS] into
; `answer` (5 bytes).
pick_answer PROC
    MOV AH, 2Ch
    INT 21h                         ; CH:CL = H:M, DH:DL = S:1/100
    MOV AX, CX
    XOR AX, DX                      ; mix
    ; AX %= NUM_WORDS -> DX:AX / BX, remainder DX
    XOR DX, DX
    MOV BX, NUM_WORDS
    DIV BX
    MOV AX, DX                      ; AX = word index
    ; offset = index * 5
    MOV BX, 5
    MUL BX                          ; DX:AX = index*5, fits in AX (index<5758, max 28785)
    MOV SI, words_table
    ADD SI, AX
    MOV DI, answer
    PUSH DS
    POP ES                          ; ES = DS so MOVSB writes into our data
    MOV CX, 5
    CLD
    REP MOVSB
    RET
pick_answer ENDP

; ---- wait_any_key ----
; Block (poll) until a key is pressed, then consume it.
wait_any_key PROC
.spin:
    MOV AH, 01h
    INT 16h
    JZ .spin
    MOV AH, 00h
    INT 16h
    RET
wait_any_key ENDP

; ---- wait_retrace_or_key ----
; Wait for one complete VGA vertical retrace pulse (~14.3 ms in text mode
; at 70 Hz), polling the keyboard on every iteration so we can exit early.
; Uses port 3DAh input-status-1: bit 3 = 1 when the CRTC is in retrace.
; Out: AL = 1 if a key is waiting in the buffer (not consumed), 0 if a
; clean retrace edge was observed.
wait_retrace_or_key PROC
.before:                            ; spin until NOT in retrace
    MOV AH, 01h
    INT 16h
    JNZ .got_key
    MOV DX, 3DAh
    IN  AL, DX
    TEST AL, 08h
    JNZ .before
.during_wait:                       ; spin until retrace begins
    MOV AH, 01h
    INT 16h
    JNZ .got_key
    MOV DX, 3DAh
    IN  AL, DX
    TEST AL, 08h
    JZ .during_wait
    XOR AL, AL
    RET
.got_key:
    MOV AL, 1
    RET
wait_retrace_or_key ENDP

; ---- delay_frames_or_key ----
; Wait for CX vertical retraces (14.3 ms each in VGA 70 Hz text mode) or
; until a key arrives in the buffer.
; In:  CX = frame count
; Out: AL = 1 if key, 0 if timeout.
delay_frames_or_key PROC
.loop:
    PUSH CX
    CALL wait_retrace_or_key
    POP CX
    OR AL, AL
    JNZ .key
    LOOP .loop
    XOR AL, AL
    RET
.key:
    MOV AL, 1
    RET
delay_frames_or_key ENDP

; ---- clear_title_region ----
; Blank the 4-row x 29-col region the bouncing title lives in (rows 7-10,
; cols 25-53) before redrawing the next frame.
clear_title_region PROC
    MOV AX, 0B800h
    MOV ES, AX
    MOV DH, 7
.row:
    ; DI = (DH * 80 + 25) * 2
    MOV AL, DH
    MOV BL, 80
    MUL BL
    ADD AX, 25
    SHL AX, 1
    MOV DI, AX
    MOV AX, (0Fh << 8) | STD_SPACE_CODE
    MOV CX, 29
    CLD
    REP STOSW
    INC DH
    CMP DH, 11
    JB .row
    RET
clear_title_region ENDP

; ---- draw_title_frame ----
; Draw the 6-letter WORDOS title using [anim_frame] to look up per-letter
; row offsets (anim_rows) and attributes (anim_colors).
draw_title_frame PROC
    ; BP = anim_frame * 6 = base offset into the two 24-byte tables
    MOV AL, [anim_frame]
    MOV AH, 6
    MUL AH
    MOV BP, AX

    XOR CX, CX                      ; CL = letter index 0..5
.loop:
    ; Row = 8 + anim_rows[BP + CL]
    MOV SI, BP
    ADD SI, CX
    MOV AL, [SI + anim_rows]
    ADD AL, 8
    MOV DH, AL

    ; Col = 25 + CL * 5
    MOV AL, CL
    MOV AH, 5
    MUL AH
    ADD AL, 25
    MOV DL, AL

    ; Attr = anim_colors[BP + CL]
    MOV AH, [SI + anim_colors]

    ; Letter = title_text[CL]
    MOV SI, CX
    MOV AL, [SI + title_text]
    CMP AL, 'A'
    JB .skip
    CMP AL, 'Z'
    JA .skip
    PUSH BP
    PUSH CX
    CALL draw_big_at_screen
    POP CX
    POP BP
.skip:
    INC CL
    CMP CL, 6
    JB .loop
    RET
draw_title_frame ENDP

; ---- show_title ----
; Title screen: bouncing "WORDOS" big letters over static subtitle/prompts.
; Animation loops until any key is pressed. Returns ZF=1 if that key was ESC.
show_title PROC
    CALL clear_screen

    ; Subtitle "A WORD GAME FOR DOS" centered on row 13
    MOV DH, 13
    MOV DL, 30
    MOV BH, 0Fh
    MOV SI, subtitle_text
    CALL draw_small_text

    ; Prompt "PRESS ANY KEY TO PLAY" centered on row 18
    MOV DH, 18
    MOV DL, 29
    MOV BH, 0Fh
    MOV SI, prompt_text
    CALL draw_small_text

    ; Quit prompt centered on row 20
    MOV DH, 20
    MOV DL, 31
    MOV BH, 0Fh
    MOV SI, quit_text
    CALL draw_small_text

    MOV BYTE [anim_frame], 0
.anim:
    CALL clear_title_region
    CALL draw_title_frame
    MOV CX, 35                      ; ~500 ms at 70 Hz VGA text mode
    CALL delay_frames_or_key
    OR AL, AL
    JNZ .got_key                    ; key waiting, bail out

    ; Timeout: advance frame (mod 4)
    MOV AL, [anim_frame]
    INC AL
    AND AL, 3
    MOV [anim_frame], AL
    JMP .anim

.got_key:
    ; Consume; ZF=1 on return if ESC
    MOV AH, 00h
    INT 16h
    CMP AL, 1Bh
    RET
show_title ENDP

; ---- show_end ----
; End screen: below the grid, show result. Waits for a keypress.
show_end PROC
    CMP BYTE [game_state], STATE_WON
    JE .won

    ; Lost: "THE WORD WAS: " + answer (5 chars)
    MOV DH, 22
    MOV DL, 30                  ; 14 + 5 = 19 chars, (80-19)/2 = 30
    MOV BH, 0Fh
    MOV SI, lost_prefix
    CALL draw_small_text

    MOV DH, 22
    MOV DL, 44                  ; 30 + 14 (length of prefix incl. colon + space)
    MOV BH, 6Fh                 ; yellow-ish so it reads as "the revealed word"
    MOV CX, 5
    MOV SI, answer
    CALL draw_small_text_n
    JMP .wait

.won:
    ; Big "YOU WIN" (7 chars at step 5 = 34 cols wide), centered at col 23
    MOV DH, 22
    MOV DL, 23
    MOV BH, 2Fh                 ; green
    MOV SI, win_text
    CALL draw_big_text

.wait:
    CALL wait_any_key
    RET
show_end ENDP

; ---- game_loop ----
; Polling key loop. Exits on win, loss, or ESC. Polling (not blocking)
; means agent86 auto-exits at 1000 empty polls once injected --events
; are exhausted.
game_loop PROC
.next:
    CMP BYTE [game_state], STATE_PLAYING
    JNE .done

    ; Poll
    MOV AH, 01h
    INT 16h
    JZ .next                    ; no key yet - spin (agent86 idle-counts this)

    ; Consume
    MOV AH, 00h
    INT 16h                     ; AL = ascii, AH = scancode

    CMP AL, 1Bh                 ; ESC -> exit
    JE .done
    CMP AL, 0Dh                 ; Enter -> submit
    JE .do_enter
    CMP AL, 08h                 ; Backspace -> delete
    JE .do_bs

    ; A-Z / a-z ?
    CMP AL, 'a'
    JB .maybe_upper
    CMP AL, 'z'
    JA .next
    SUB AL, 'a' - 'A'           ; uppercase
    JMP .do_letter
.maybe_upper:
    CMP AL, 'A'
    JB .next
    CMP AL, 'Z'
    JA .next
.do_letter:
    CALL put_letter
    JMP .next
.do_bs:
    CALL backspace
    JMP .next
.do_enter:
    CALL submit_guess
    JMP .next
.done:
    RET
game_loop ENDP

; ==== Game state / data ====
current_row:   DB 0
current_col:   DB 0
game_state:    DB STATE_PLAYING

guess_letters: DB 0, 0, 0, 0, 0       ; letters of the in-progress row
answer:        DB 0, 0, 0, 0, 0       ; filled by pick_answer at startup
marks:         DB 0, 0, 0, 0, 0       ; 0=grey, 1=yellow, 2=green
answer_used:   DB 0, 0, 0, 0, 0       ; grading scratch

; marks[] value -> tile attribute
attr_table:    DB GRAY_ATTR, YELLOW_ATTR, GREEN_ATTR

; ---- Title animation ----
anim_frame:    DB 0              ; 0..3

; Row offsets (signed byte) per (frame, letter). Base row = 8.
; Frame 0: flat.
; Frame 1: W up, O down, R up, D down, O up, S down.
; Frame 2: flat.
; Frame 3: opposite of frame 1.
anim_rows:
    DB  0,  0,  0,  0,  0,  0
    DB -1,  1, -1,  1, -1,  1
    DB  0,  0,  0,  0,  0,  0
    DB  1, -1,  1, -1,  1, -1

; Attribute per (frame, letter). Flat frames stay green; wavy frames flash
; the "up" letters yellow for a bit of extra pop.
anim_colors:
    DB GREEN_ATTR, GREEN_ATTR, GREEN_ATTR, GREEN_ATTR, GREEN_ATTR, GREEN_ATTR
    DB YELLOW_ATTR, GREEN_ATTR, YELLOW_ATTR, GREEN_ATTR, YELLOW_ATTR, GREEN_ATTR
    DB GREEN_ATTR, GREEN_ATTR, GREEN_ATTR, GREEN_ATTR, GREEN_ATTR, GREEN_ATTR
    DB GREEN_ATTR, YELLOW_ATTR, GREEN_ATTR, YELLOW_ATTR, GREEN_ATTR, YELLOW_ATTR

; ---- UI strings (ASCII, null-terminated) ----
title_text:    DB 'WORDOS', 0
subtitle_text: DB 'A WORD GAME FOR DOS', 0
prompt_text:   DB 'PRESS ANY KEY TO PLAY', 0
quit_text:     DB 'PRESS ESC TO QUIT', 0
win_text:      DB 'YOU WIN', 0
lost_prefix:   DB 'THE WORD WAS  ', 0

; ==== Font data ====
INCLUDE "big_font.inc"

; ==== Word list ====
INCLUDE "words.inc"
