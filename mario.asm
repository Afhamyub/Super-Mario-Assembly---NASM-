; EL2003 Super Mario Engine - 16-bit DOS .COM
; Assemble: nasm -f bin -o MARIO.COM mario.asm
bits 16
org 100h

; -----------------------------------------------------------------------------
; Constants: map tiles, game states, and keyboard scan codes (Module 1)
; -----------------------------------------------------------------------------

%define SKY        0
%define GROUND     1
%define BRICK      2
%define QCOIN      3
%define QMUSH      4
%define EMPTY      5
%define PIPE_L     6
%define PIPE_R     7
%define PIPE_BL    8
%define PIPE_BR    9
%define STAIR      10
%define COIN       11
%define FLAG       12

%define TITLE      0
%define PLAYING    1
%define PAUSED     2
%define DYING      3
%define LIFELOST   4
%define WINSEQ     5
%define COMPLETE   6
%define GAMEOVER   7
%define EXITGAME   8

%define LEFT       04Bh
%define RIGHT      04Dh
%define UP         048h
%define DOWN       050h
%define SHIFT      02Ah
%define SPACE      039h
%define PKEY       019h
%define ENTER      01Ch
%define ESCAPE     001h

jmp start

; =============================================================================
; OWNER: S1  |  SLOT: S1-C2
; Program startup, frame loop, clean exit, fatal exit (Modules 1, 5)
; >>> S1-C2 <<<
; =============================================================================

; =============================================================================
; OWNER: S1  |  SLOT: S1-C3
; Keyboard and timer interrupt handlers, key_pressed (Modules 7, 8)
; >>> S1-C3 <<<
; =============================================================================

; =============================================================================
; OWNER: S1  |  SLOT: S1-C4
; Level map creation and map access: init_level, get_tile, tile_solid (Module 3)
; >>> S1-C4 <<<
; =============================================================================

; =============================================================================
; OWNER: S1  |  SLOT: S1-C5
; Drawing primitives and bitmap text (Modules 2, 4)
; >>> S1-C5 <<<
; =============================================================================

; =============================================================================
; OWNER: S1  |  SLOT: S1-C6
; Off-screen frame, map and tile drawing, camera (Modules 2, 3, 6)
; >>> S1-C6 <<<
; =============================================================================

; =============================================================================
; OWNER: S2  |  SLOT: S2-C1
; Hero coordinate accessors and 8.8 fixed-point hero state (Module 9)
; >>> S2-C1 <<<
; =============================================================================

; =============================================================================
; OWNER: S2  |  SLOT: S2-C2
; Hero movement and physics: update_mario (Module 9)
; >>> S2-C2 <<<
; =============================================================================

; =============================================================================
; OWNER: S2  |  SLOT: S2-C3
; Tile collision: collide_horizontal, collide_vertical (Module 10)
; >>> S2-C3 <<<
; =============================================================================

; =============================================================================
; OWNER: S2  |  SLOT: S2-C4
; Blocks and coins: hit_block, collect_coins, update_coin_pop (Module 6)
; >>> S2-C4 <<<
; =============================================================================

; =============================================================================
; OWNER: S2  |  SLOT: S2-C5
; Entity collision: overlap_entity, resolve_entities (Module 12)
; >>> S2-C5 <<<
; =============================================================================


; -----------------------------------------------------------------------------
; Original sprite artwork and initial enemy records (Modules 4 and 11)
; -----------------------------------------------------------------------------

; Original 16x16 sprite artwork. A dot is transparent.
; =============================================================================
; OWNER: S2  |  SLOT: S2-C6
; Hero drawing and hero sprite artwork (Modules 4, 9)
; >>> S2-C6 <<<
; =============================================================================

; =============================================================================
; OWNER: S3  |  SLOT: S3-C1
; Score and lives: add_score, add_coin, add_life (Module 13)
; >>> S3-C1 <<<
; =============================================================================

; =============================================================================
; OWNER: S3  |  SLOT: S3-C2
; Decimal conversion and HUD drawing (Module 13)
; >>> S3-C2 <<<
; =============================================================================

; =============================================================================
; OWNER: S3  |  SLOT: S3-C3
; Game states, menus, restart: dispatch_state, state_*, reset_level (Modules 14, 15)
; >>> S3-C3 <<<
; =============================================================================

; =============================================================================
; OWNER: S3  |  SLOT: S3-C4
; Enemies and shells: update_enemies, enemy_contact_turn, shell_kills (Module 11)
; >>> S3-C4 <<<
; =============================================================================

; =============================================================================
; OWNER: S3  |  SLOT: S3-C5
; Stomps, shell kicks, mushroom power-up and their sprites (Modules 11, 12)
; >>> S3-C5 <<<
; =============================================================================

; =============================================================================
; OWNER: S3  |  SLOT: S3-C6
; Clock, death, win sequence and end screens (Modules 8, 14, 15)
; >>> S3-C6 <<<
; =============================================================================

; -----------------------------------------------------------------------------
; State, input, world, actor, and renderer data (Module 1)
; -----------------------------------------------------------------------------

stack_space times 2048 db 0
stack_top:
program_end:
