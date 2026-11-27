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
; -----------------------------------------------------------------------------
; Program setup, frame loop, and exit (Modules 1, 5, 15)
; -----------------------------------------------------------------------------

; Name: Start
; Purpose: initialise the COM segment, memory, video and interrupt hooks.
; Inputs: none. Output: enters the timer-driven main loop. Registers: initialised.
; The program owns one code/data/stack segment. The 64,000-byte image lives
; in a separately allocated DOS block.
start:
    cli
    mov ax,cs
    mov ds,ax
    mov es,ax
    mov ss,ax
    mov sp,stack_top
    sti
    mov bx,program_end+15
    mov cl,4
    shr bx,cl
    mov ah,04Ah
    int 021h
    jnc .resized
    jmp fatal_exit
.resized:
    mov bx,0FA0h                ; 64000 / 16 paragraphs
    mov ah,048h
    int 021h
    jnc .allocated
    jmp fatal_exit
.allocated:
    mov [buffer_seg],ax
    mov ax,cs
    mov ds,ax
    call init_level
    call reset_level
    mov ax,00013h
    int 010h
    mov ax,01130h
    mov bh,03h                 ; BIOS 8x8 font
    int 010h
    mov [font_seg],es
    mov [font_off],bp
    mov ax,03509h
    int 021h
    mov [old_keyboard],bx
    mov [old_keyboard+2],es
    mov ax,0351Ch
    int 021h
    mov [old_timer],bx
    mov [old_timer+2],es
    mov dx,keyboard_isr
    mov ax,02509h
    int 021h
    mov dx,timer_isr
    mov ax,0251Ch
    int 021h
    mov ax,[buffer_seg]
    mov es,ax
    call draw_frame
main_loop:
    mov ax,[ticks]
.wait:
    cmp ax,[ticks]
    je .wait
    mov ax,[ticks]
    sub ax,[last_tick]
    mov [tick_delta],ax
    add [last_tick],ax
    call dispatch_state
    call draw_frame
    cmp byte [game_state],EXITGAME
    jne main_loop
; Name: CleanExit
; Purpose: restore both vectors and text mode, free the buffer and return to DOS.
; Inputs/outputs: none. Registers: program is terminating.
clean_exit:
    mov dx,[old_keyboard]
    mov ax,[old_keyboard+2]
    mov ds,ax
    mov ax,02509h
    int 021h
    mov ax,cs
    mov ds,ax
    mov dx,[old_timer]
    mov ax,[old_timer+2]
    mov ds,ax
    mov ax,0251Ch
    int 021h
    mov ax,cs
    mov ds,ax
    mov ax,00003h
    int 010h
    mov ax,[buffer_seg]
    mov es,ax
    mov ah,049h
    int 021h
; Name: FatalExit
; Purpose: return to DOS when required memory could not be prepared.
; Inputs/outputs: none. Registers: program is terminating.
fatal_exit:
    mov ax,04C00h
    int 021h

old_keyboard dd 0
old_timer dd 0
buffer_seg dw 0
code_seg dw 0
font_seg dw 0
font_off dw 0
ticks dw 0
last_tick dw 0
tick_delta dw 0
; =============================================================================

; =============================================================================
; OWNER: S1  |  SLOT: S1-C3
; Keyboard and timer interrupt handlers, key_pressed (Modules 7, 8)
; -----------------------------------------------------------------------------
; Keyboard and timer interrupts (Modules 7 and 8)
; -----------------------------------------------------------------------------

; Name: KeyboardISR
; Purpose: consume IRQ1 make/break codes into held-key and event tables.
; Inputs: scan code at port 60h. Output: tables updated. Preserves AX,BX,DS.
keyboard_isr:
    push ax
    push bx
    push ds
    mov ax,cs
    mov ds,ax
    in al,060h
    cmp al,0E0h
    je .ack
    mov bl,al
    xor bh,bh
    and bx,007Fh
    test al,080h
    jnz .released
    mov byte [key_state+bx],1
    mov byte [key_event+bx],1
    jmp .ack
.released:
    mov byte [key_state+bx],0
.ack:
    in al,061h
    mov ah,al
    or al,080h
    out 061h,al
    mov al,ah
    out 061h,al
    mov al,020h
    out 020h,al
    pop ds
    pop bx
    pop ax
    iret

; Name: TimerISR
; Purpose: count standard 18.2 Hz ticks and chain the previous INT 1Ch vector.
; Inputs: timer interrupt. Output: ticks incremented. Preserves AX,DS.
timer_isr:
    push ax
    push ds
    push cs
    pop ds
    inc word [ticks]
    pushf
    call far [cs:old_timer]
    pop ds
    pop ax
    iret

; Name: KeyPressed
; Purpose: consume one latched make event for a scan code.
; Input: scan code word on the stack.  Output: AL=0 or 1.
; Preserves: BX, BP.  AX is the documented return register.
key_pressed:
    push bp
    mov bp,sp
    push bx
    mov bx,[bp+4]
    xor bh,bh
    mov al,[key_event+bx]
    mov byte [key_event+bx],0
    pop bx
    pop bp
    ret 2

key_state times 128 db 0
key_event times 128 db 0
; =============================================================================

; =============================================================================
; OWNER: S1  |  SLOT: S1-C4
; Level map creation and map access: init_level, get_tile, tile_solid (Module 3)
; -----------------------------------------------------------------------------
; Level map and life/game reset (Modules 3 and 15)
; -----------------------------------------------------------------------------

; Name: InitLevel
; Purpose: create the original 60x12 map once.
; Inputs/outputs: none except original_map. Preserves all general registers and ES.
init_level:
    push es
    push ax
    push bx
    push cx
    push dx
    push di
    cld
    mov ax,ds
    mov es,ax
    mov di,original_map
    mov cx,720
    xor al,al
    rep stosb
    mov di,original_map+600
    mov cx,120
    mov al,GROUND
    rep stosb
    ; two three-tile pits, columns 18..20 and 39..41
    mov bx,18
.pit_a:
    mov byte [original_map+600+bx],SKY
    mov byte [original_map+660+bx],SKY
    inc bx
    cmp bx,21
    jb .pit_a
    mov bx,39
.pit_b:
    mov byte [original_map+600+bx],SKY
    mov byte [original_map+660+bx],SKY
    inc bx
    cmp bx,42
    jb .pit_b
    ; two pipes, respectively two and three tiles tall
    mov byte [original_map+480+25],PIPE_L
    mov byte [original_map+480+26],PIPE_R
    mov byte [original_map+540+25],PIPE_BL
    mov byte [original_map+540+26],PIPE_BR
    mov byte [original_map+420+35],PIPE_L
    mov byte [original_map+420+36],PIPE_R
    mov byte [original_map+480+35],PIPE_BL
    mov byte [original_map+480+36],PIPE_BR
    mov byte [original_map+540+35],PIPE_BL
    mov byte [original_map+540+36],PIPE_BR
    mov bx,10
.brick1:
    mov byte [original_map+420+bx],BRICK
    inc bx
    cmp bx,15
    jb .brick1
    mov bx,29
.brick2:
    mov byte [original_map+360+bx],BRICK
    inc bx
    cmp bx,34
    jb .brick2
    mov byte [original_map+480+5],QCOIN
    mov byte [original_map+420+15],QCOIN
    mov byte [original_map+360+27],QCOIN
    mov byte [original_map+480+7],QMUSH
    mov byte [original_map+360+34],QMUSH
    ; Keep column 15 as the third coin question block.  These four
    ; free coins include two above the first pit.
    mov bx,16
.coins1:
    mov byte [original_map+420+bx],COIN
    inc bx
    cmp bx,20
    jb .coins1
    mov bx,39
.coins2:
    mov byte [original_map+420+bx],COIN
    inc bx
    cmp bx,43
    jb .coins2
    mov byte [original_map+480+22],COIN
    mov byte [original_map+480+23],COIN
    mov byte [original_map+480+44],COIN
    mov byte [original_map+480+45],COIN
    ; four ascending stair steps and seven-tile flag pole
    mov bx,50
    mov cx,4
.stairs:
    mov di,bx
    mov ax,10
    sub ax,cx
    ; step heights: 1,2,3,4
    mov dx,5
    sub dx,cx
.step_tile:
    push bx
    push cx
    push dx
    mov ax,10
    sub ax,dx
    mov cx,60
    mul cx
    add ax,di
    mov bx,ax
    mov byte [original_map+bx],STAIR
    pop dx
    pop cx
    pop bx
    dec dx
    jnz .step_tile
    inc bx
    loop .stairs
    mov bx,2
.flag:
    mov ax,bx
    mov cx,60
    mul cx
    add ax,57
    mov di,ax
    mov byte [original_map+di],FLAG
    inc bx
    cmp bx,9
    jb .flag
    mov byte [original_map+540+57],STAIR
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    pop es
    ret

; Name: GetTile
; Purpose: look up one tile in the working map; outside coordinates are sky.
; Inputs: world x and pixel y words on the stack.
; Outputs: AL=tile code, SI=map index or FFFFh.  Preserves BX,CX,DX,BP.
get_tile:
    push bp
    mov bp,sp
    push bx
    push cx
    push dx
    mov ax,[bp+4]
    mov bx,[bp+6]
    cmp ax,0
    jl .sky
    cmp ax,960
    jae .sky
    cmp bx,0
    jl .sky
    cmp bx,192
    jae .sky
    mov cl,4
    shr ax,cl
    mov si,ax
    mov ax,bx
    shr ax,cl
    mov bx,60
    mul bx
    add ax,si
    mov si,ax
    mov al,[working_map+si]
    jmp .done
.sky:
    xor al,al
    mov si,0FFFFh
.done:
    pop dx
    pop cx
    pop bx
    pop bp
    ret 4
tile_solid:
    ; Input: tile code word on stack. Output: AL boolean. Preserves BP.
    push bp
    mov bp,sp
    mov al,[bp+4]
    cmp al,SKY
    je .no
    cmp al,COIN
    je .no
    cmp al,FLAG
    je .no
    mov al,1
    pop bp
    ret 2
.no:
    xor al,al
    pop bp
    ret 2
original_map times 720 db 0
working_map times 720 db 0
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
