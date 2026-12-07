;=====================================================================
; vdg_dodge.asm -- tiny homebrew "Dodge" game for the C128 VDC (8563)
;---------------------------------------------------------------------
; Uses the same MC6847-style 32x16 text mode as vdg6847_final2.asm:
;   32x16 chars, 8x8 pixels, MC6847 charset at VDC $2000, green on green.
;
; Controls (joystick in port 2):
;   LEFT/RIGHT = move  |  FIRE = restart after game over
;
; Assemble:
;   vasm6502_oldstyle -Fbin -o vdg_dodge.bin vdg_dodge.asm
;   (printf '\x00\x10'; cat vdg_dodge.bin) > vdg_dodge.prg
; Run from 80-column screen: SYS 4096
;=====================================================================

        org $1000

;--- VDC I/O ---------------------------------------------------------
VDC_A   = $d600
VDC_D   = $d601

;--- VDC registers ---------------------------------------------------
R_HD    = 1
R_VD    = 6
R_CTV   = 9
R_CM    = 10
R_DSHI  = 12
R_DSLO  = 13
R_UAHI  = 18
R_UALO  = 19
R_MODE  = 25
R_COL   = 26
R_AIR   = 27
R_CSET  = 28
R_DATA  = 31

;--- constants -------------------------------------------------------
SCREEN  = $0000
CHARSET = $2000
COLS    = 32
ROWS    = 16
COLOR   = $54               ; fg light green (5), bg green (4)

;--- zero page -------------------------------------------------------
zp_ptr  = $fb               ; VDC update address scratch (lo/hi)
zp_tmp  = $fd
zp_idx  = $fe               ; message index scratch
player  = $02               ; player X (0-31)
rockx   = $03               ; rock X
rocky   = $04               ; rock Y (0-15)
score   = $05
rnd     = $06               ; RNG state
delayv  = $07               ; speed

        sei
        ldx #$ff
        txs
        lda #$ff            ; CIA1 port A = input (joystick port 2 reads $dc00)
        sta $dc02
        lda #$00
        sta $dc03

        jsr vdc_init
        jsr load_font

game_start:
        lda #15
        sta player
        lda #0
        sta score
        lda #8
        sta rockx
        lda #0
        sta rocky
        lda #$a7
        sta rnd
        lda #$06
        sta delayv

        jsr clear_screen
        jsr draw_hud

main_loop:
        jsr erase_rock
        jsr erase_player

        jsr move_player
        jsr move_rock

        jsr draw_player
        jsr draw_rock

        jsr check_hit
        bcs game_over

        jsr delay
        jmp main_loop

game_over:
        ; show "GAME OVER FIRE" on row 7, col 9
        ldx #0
.go_msg:
        lda msg_over,x
        beq .go_wait
        stx zp_idx
        pha
        txa
        clc
        adc #9              ; column
        tax
        ldy #7
        pla                 ; char
        jsr plot_char
        ldx zp_idx
        inx
        bne .go_msg
.go_wait:
        jsr delay
        lda $dc00
        and #$10            ; fire?
        bne .go_wait
.go_rel:
        lda $dc00
        and #$10
        beq .go_rel
        jmp game_start

;---------------------------------------------------------------------
; move_player -- joystick left/right
;---------------------------------------------------------------------
move_player:
        lda $dc00
        tax
        and #$04            ; left
        bne .no_left
        lda player
        beq .no_left
        dec player
.no_left:
        txa
        and #$08            ; right
        bne .no_right
        lda player
        cmp #COLS-1
        bcs .no_right
        inc player
.no_right:
        rts

;---------------------------------------------------------------------
; move_rock -- fall down; respawn at top on exit
;---------------------------------------------------------------------
move_rock:
        inc rocky
        lda rocky
        cmp #ROWS
        bcc .ok
        ; respawn
        jsr rand
        and #$1f
        sta rockx
        lda #0
        sta rocky
        inc score
        jsr draw_hud
        ; speed up slightly every 8 points (min 2)
        lda score
        and #$07
        bne .ok
        lda delayv
        cmp #2
        bcc .ok
        dec delayv
.ok:    rts

;---------------------------------------------------------------------
; check_hit -- carry set if rock hits player on bottom row
;---------------------------------------------------------------------
check_hit:
        lda rocky
        cmp #ROWS-1
        bne .safe
        lda rockx
        cmp player
        bne .safe
        sec
        rts
.safe:  clc
        rts

;---------------------------------------------------------------------
; draw / erase helpers
;---------------------------------------------------------------------
draw_player:
        lda #$2a            ; '*'
        ldx player
        ldy #ROWS-1
        jmp plot_char

erase_player:
        lda #$20
        ldx player
        ldy #ROWS-1
        jmp plot_char

draw_rock:
        lda rocky
        cmp #ROWS
        bcs .r
        lda #$0f            ; 'O'
        ldx rockx
        ldy rocky
        jmp plot_char
.r:     rts

erase_rock:
        lda rocky
        cmp #ROWS
        bcs .r2
        lda #$20
        ldx rockx
        ldy rocky
        jmp plot_char
.r2:    rts

;---------------------------------------------------------------------
; draw_hud -- "SCORE:" + hex score on row 0
;---------------------------------------------------------------------
draw_hud:
        ldx #0
.h:     lda msg_score,x
        beq .n
        stx zp_idx
        pha
        txa
        tax                 ; X = column
        ldy #0
        pla
        jsr plot_char
        ldx zp_idx
        inx
        bne .h
.n:     lda score
        lsr
        lsr
        lsr
        lsr
        jsr hex_digit
        ldx #6
        ldy #0
        jsr plot_char
        lda score
        and #$0f
        jsr hex_digit
        ldx #7
        ldy #0
        jmp plot_char

hex_digit:
        cmp #10
        bcc .d
        adc #6              ; carry set
.d:     adc #$30
        rts

;---------------------------------------------------------------------
; plot_char -- write A to screen cell X(col), Y(row)
;---------------------------------------------------------------------
plot_char:
        sta zp_tmp
        tya
        asl
        asl
        asl
        asl
        asl                 ; *32 low byte (Y*32)
        sta zp_ptr
        tya
        lsr
        lsr
        lsr                 ; high = Y>>3
        sta zp_ptr+1
        txa
        clc
        adc zp_ptr
        sta zp_ptr
        bcc .no
        inc zp_ptr+1
.no:
        jsr set_uaddr
        lda zp_tmp
        jmp putbyte

;---------------------------------------------------------------------
; clear_screen -- fill 32x16 with spaces
;---------------------------------------------------------------------
clear_screen:
        lda #<SCREEN
        sta zp_ptr
        lda #>SCREEN
        sta zp_ptr+1
        jsr set_uaddr
        ldx #2              ; 2 pages = 512 bytes
.clp:   ldy #0
.cl1:   lda #$20
        jsr putbyte_raw
        iny
        bne .cl1
        dex
        bne .clp
        rts

; putbyte_raw: write A to VDC data reg, preserves A, clobbers X
putbyte_raw:
        pha
        ldx #R_DATA
        jsr wreg
        pla
        rts

;---------------------------------------------------------------------
; delay -- simple speed control
;---------------------------------------------------------------------
delay:
        ldy delayv
.dy2:   ldx #$ff
.dy1:   dex
        bne .dy1
        dey
        bne .dy2
        rts

;---------------------------------------------------------------------
; rand -- 8-bit LFSR, returns in A
;---------------------------------------------------------------------
rand:
        lda rnd
        beq .seed
        asl
        bcc .noeor
        eor #$1d
.noeor: sta rnd
        rts
.seed:  lda #$a7
        sta rnd
        rts

;---------------------------------------------------------------------
; VDC setup (same as vdg6847_final2.asm)
;---------------------------------------------------------------------
vdc_init:
        lda #COLS
        ldx #R_HD
        jsr wreg
        lda #ROWS
        ldx #R_VD
        jsr wreg
        lda #$07
        ldx #R_CTV
        jsr wreg
        lda #$20
        ldx #R_CM
        jsr wreg
        lda #$00
        ldx #R_MODE
        jsr wreg
        lda #COLOR
        ldx #R_COL
        jsr wreg
        lda #0
        ldx #R_AIR
        jsr wreg
        lda #>CHARSET
        ldx #R_CSET
        jsr wreg
        lda #>SCREEN
        ldx #R_DSHI
        jsr wreg
        lda #<SCREEN
        ldx #R_DSLO
        jmp wreg            ; tail call

;---------------------------------------------------------------------
; load_font -- upload 64 glyphs (1024 bytes) to VDC $2000
;---------------------------------------------------------------------
load_font:
        lda #<CHARSET
        sta zp_ptr
        lda #>CHARSET
        sta zp_ptr+1
        jsr set_uaddr
        ldy #0
.lf0:   lda font+0,y
        jsr putbyte
        iny
        bne .lf0
        ldy #0
.lf1:   lda font+256,y
        jsr putbyte
        iny
        bne .lf1
        ldy #0
.lf2:   lda font+512,y
        jsr putbyte
        iny
        bne .lf2
        ldy #0
.lf3:   lda font+768,y
        jsr putbyte
        iny
        bne .lf3
        rts

;---------------------------------------------------------------------
; VDC primitives
;---------------------------------------------------------------------
wreg:   stx VDC_A
.wr1:   bit VDC_A
        bpl .wr1
        sta VDC_D
        rts

set_uaddr:
        lda zp_ptr+1
        ldx #R_UAHI
        jsr wreg
        lda zp_ptr
        ldx #R_UALO
        jmp wreg            ; tail call

putbyte:
        ldx #R_DATA
        jmp wreg            ; tail call

;---------------------------------------------------------------------
; Messages (MC6847 charset: A=1 ... Z=26, 0=0x30..9=0x39, space=0x20)
;---------------------------------------------------------------------
msg_score:
        db $13,$03,$0F,$12,$05,$3A,$00   ; "SCORE:"
msg_over:
        db $07,$01,$0D,$05,$20,$0F,$16,$05,$12,$20,$06,$09,$12,$05,$00 ; "GAME OVER FIRE"

;---------------------------------------------------------------------
; MC6847 font (64 glyphs * 16 bytes = 1024) - same as vdg6847_final2
;---------------------------------------------------------------------
font:
        db $38,$44,$04,$34,$54,$54,$38,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$10,$28,$44,$44,$7C,$44,$44,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$78,$24,$24,$38
        db $24,$24,$78,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $38,$44,$40,$40,$40,$44,$38,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$78,$24,$24,$24,$24,$24,$78,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$7C,$40,$40,$70
        db $40,$40,$7C,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $7C,$40,$40,$70,$40,$40,$40,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$3C,$40,$40,$4C,$44,$44,$3C,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$44,$44,$44,$7C
        db $44,$44,$44,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $38,$10,$10,$10,$10,$10,$38,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$04,$04,$04,$04,$44,$44,$38,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$44,$48,$50,$60
        db $50,$48,$44,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $40,$40,$40,$40,$40,$40,$7C,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$44,$6C,$54,$54,$44,$44,$44,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$44,$64,$54,$4C
        db $44,$44,$44,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $7C,$44,$44,$44,$44,$44,$7C,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$78,$44,$44,$78,$40,$40,$40,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$38,$44,$44,$44
        db $54,$48,$34,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $78,$44,$44,$78,$50,$48,$44,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$38,$44,$20,$10,$08,$44,$38,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$7C,$10,$10,$10
        db $10,$10,$10,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $44,$44,$44,$44,$44,$44,$38,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$44,$44,$44,$28,$28,$10,$10,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$44,$44,$44,$54
        db $54,$6C,$44,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $44,$44,$28,$10,$28,$44,$44,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$44,$44,$28,$10,$10,$10,$10,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$7C,$04,$08,$10
        db $20,$40,$7C,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $70,$40,$40,$40,$40,$40,$70,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$40,$40,$20,$10,$08,$04,$04,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$1C,$04,$04,$04
        db $04,$04,$1C,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $10,$38,$54,$10,$10,$10,$10,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$00,$10,$20,$7C,$20,$10,$00,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $10,$10,$10,$10,$10,$00,$10,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$28,$28,$28,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$28,$28,$6C,$00
        db $6C,$28,$28,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $10,$3C,$40,$38,$04,$78,$10,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$64,$64,$08,$10,$20,$4C,$4C,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$20,$50,$50,$20
        db $54,$48,$34,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $30,$30,$30,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$10,$20,$40,$40,$40,$20,$10,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$10,$08,$04,$04
        db $04,$08,$10,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $00,$10,$38,$7C,$38,$10,$00,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$00,$10,$10,$7C,$10,$10,$00,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$60
        db $60,$20,$40,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $00,$00,$00,$7C,$00,$00,$00,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$00,$60,$60,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$04,$04,$08,$10
        db $20,$40,$40,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $30,$48,$48,$48,$48,$48,$30,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$10,$30,$10,$10,$10,$10,$38,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$38,$44,$04,$38
        db $40,$40,$7C,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $38,$44,$04,$08,$04,$44,$38,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$08,$18,$28,$7C,$08,$08,$08,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$7C,$40,$78,$04
        db $04,$44,$38,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $38,$40,$40,$78,$44,$44,$38,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$7C,$04,$08,$10,$20,$40,$40,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$38,$44,$44,$38
        db $44,$44,$38,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $38,$44,$44,$3C,$04,$04,$38,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$00,$30,$30,$00,$30,$30,$00,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$30,$30,$00,$30
        db $30,$10,$20,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $08,$10,$20,$40,$20,$10,$08,$00,$00,$00,$00,$00
        db $00,$00,$00,$00,$00,$00,$7C,$00,$7C,$00,$00,$00
        db $00,$00,$00,$00,$00,$00,$00,$00,$20,$10,$08,$04
        db $08,$10,$20,$00,$00,$00,$00,$00,$00,$00,$00,$00
        db $30,$48,$08,$10,$10,$00,$10,$00,$00,$00,$00,$00
        db $00,$00,$00,$00
