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
; -----------------------------------------------------------------------------
; Drawing primitives, sprites, and bitmap text (Modules 2 and 4)
; -----------------------------------------------------------------------------

; Name: PutPixel
; Purpose: plot one clipped pixel; y*320 is y*256 + y*64.
; Inputs: x,y,colour on stack. Output: frame buffer. Preserves used registers.
put_pixel:
    push bp
    mov bp,sp
    push ax
    push bx
    push cx
    push dx
    push di
    mov ax,[bp+4]
    cmp ax,0
    jl .done
    cmp ax,320
    jae .done
    mov bx,[bp+6]
    cmp bx,0
    jl .done
    cmp bx,200
    jae .done
    mov dx,bx
    mov cl,8
    shl bx,cl
    mov cl,6
    shl dx,cl
    add bx,dx
    add bx,ax
    mov di,bx
    mov ax,[bp+8]
    mov [es:di],al
.done:
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    pop bp
    ret 6
fill_rect:
    ; Name: FillRect. Purpose: draw one clipped solid rectangle.
    ; Inputs: x,y,w,h,colour on stack. Output: frame buffer. Preserves registers.
    push bp
    mov bp,sp
    push ax
    push bx
    push cx
    push dx
    push di
    mov ax,[bp+4]
    mov [rect_x],ax
    mov ax,[bp+6]
    mov [rect_y],ax
    mov ax,[bp+8]
    mov [rect_w],ax
    mov ax,[bp+10]
    mov [rect_h],ax
    mov ax,[bp+12]
    mov [rect_color],al
    cmp word [rect_x],0
    jge .clip_y
    mov ax,[rect_x]
    add [rect_w],ax
    mov word [rect_x],0
.clip_y:
    cmp word [rect_y],0
    jge .clip_right
    mov ax,[rect_y]
    add [rect_h],ax
    mov word [rect_y],0
.clip_right:
    mov ax,320
    sub ax,[rect_x]
    cmp [rect_w],ax
    jle .clip_bottom
    mov [rect_w],ax
.clip_bottom:
    mov ax,200
    sub ax,[rect_y]
    cmp [rect_h],ax
    jle .validate
    mov [rect_h],ax
.validate:
    cmp word [rect_w],0
    jle .done
    cmp word [rect_h],0
    jle .done
    mov ax,[rect_y]
    mov bx,ax
    mov cl,8
    shl bx,cl                  ; y * 256
    mov cl,6
    shl ax,cl                  ; y * 64
    add ax,bx
    add ax,[rect_x]
    mov di,ax
    mov dx,[rect_h]
    mov bl,[rect_color]
    cld
.row:
    mov cx,[rect_w]
    mov al,bl
    rep stosb
    add di,320
    sub di,[rect_w]
    dec dx
    jnz .row
.done:
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    pop bp
    ret 10

; Name: DrawSprite. Purpose: draw a clipped transparent sprite.
; Inputs: x,y,address,flags on stack; bit 0 mirrors, bit 1 selects 16x32.
; Output: frame buffer. Preserves all registers.
draw_sprite:
    push bp
    mov bp,sp
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov ax,[bp+4]
    mov [spr_x],ax
    mov ax,[bp+6]
    mov [spr_y],ax
    mov ax,[bp+8]
    mov [spr_ptr],ax
    mov ax,[bp+10]
    mov [spr_flags],al
    mov word [spr_row],0
.row:
    mov ax,[spr_row]
    mov bx,16
    test byte [spr_flags],2
    jz .height_ok
    mov bx,32
.height_ok:
    cmp word [spr_row],bx
    jb .row_start
    jmp .done
.row_start:
    shl ax,1
    shl ax,1
    shl ax,1
    shl ax,1
    add ax,[spr_ptr]
    mov [spr_line],ax
    mov word [spr_col],0
.col:
    mov bx,[spr_col]
    test byte [spr_flags],1
    jz .source_col
    mov ax,15
    sub ax,bx
    mov bx,ax
.source_col:
    mov si,[spr_line]
    add si,bx
    mov al,[si]
    cmp al,'.'
    je .next_col
    cmp al,'R'
    jne .blue
    mov dl,4
    jmp .plot
.blue:
    cmp al,'B'
    jne .skin
    mov dl,1
    jmp .plot
.skin:
    cmp al,'S'
    jne .brown
    mov dl,14
    jmp .plot
.brown:
    cmp al,'D'
    jne .green
    mov dl,6
    jmp .plot
.green:
    cmp al,'G'
    jne .white
    mov dl,2
    jmp .plot
.white:
    cmp al,'W'
    jne .yellow
    mov dl,15
    jmp .plot
.yellow:
    cmp al,'Y'
    jne .dark
    mov dl,44
    jmp .plot
.dark:
    mov dl,8
.plot:
    mov ax,[spr_x]
    add ax,[spr_col]
    cmp ax,0
    jl .next_col
    cmp ax,320
    jae .next_col
    mov [plot_x],ax
    mov ax,[spr_y]
    add ax,[spr_row]
    cmp ax,0
    jl .next_col
    cmp ax,200
    jae .next_col
    push dx
    mov bx,320
    mul bx
    pop dx
    add ax,[plot_x]
    mov di,ax
    mov [es:di],dl
.next_col:
    inc word [spr_col]
    cmp word [spr_col],16
    jb .col
    inc word [spr_row]
    jmp .row
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    pop bp
    ret 8

; Name: DrawText. Purpose: copy BIOS-font text into the off-screen buffer.
; Inputs: x,y,string,colour on stack. Output: frame buffer. Preserves registers.
draw_text:
    push bp
    mov bp,sp
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov ax,[bp+4]
    mov [text_x],ax
    mov ax,[bp+6]
    mov [text_y],ax
    mov si,[bp+8]
    mov ax,[bp+10]
    mov [text_color],al
.char:
    mov al,[si]
    or al,al
    jz .done
    xor ah,ah
    push ax
    call draw_char
    add word [text_x],8
    inc si
    jmp .char
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    pop bp
    ret 8
draw_char:
    ; Name: DrawChar. Purpose: draw one clipped BIOS-font glyph.
    ; Input: character word on stack. Output: frame buffer. Preserves registers.
    push bp
    mov bp,sp
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push ds
    mov ax,[bp+4]
    xor ah,ah
    shl ax,1
    shl ax,1
    shl ax,1
    add ax,[font_off]
    mov si,ax
    mov ax,[font_seg]
    mov ds,ax
    xor cx,cx
.row:
    mov dl,[si]
    mov bx,0
.bit:
    test dl,080h
    jz .next
    mov ax,[cs:text_x]
    add ax,bx
    cmp ax,0
    jl .next
    cmp ax,320
    jae .next
    mov [cs:plot_x],ax
    mov ax,[cs:text_y]
    add ax,cx
    cmp ax,0
    jl .next
    cmp ax,200
    jae .next
    push bx
    push dx
    mov bx,320
    mul bx
    pop dx
    add ax,[cs:plot_x]
    mov di,ax
    mov al,[cs:text_color]
    mov [es:di],al
    pop bx
.next:
    shl dl,1
    inc bx
    cmp bx,8
    jb .bit
    inc si
    inc cx
    cmp cx,8
    jb .row
    pop ds
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    pop bp
    ret 2

rect_x dw 0
rect_y dw 0
rect_w dw 0
rect_h dw 0
rect_color db 0
spr_x dw 0
spr_y dw 0
spr_ptr dw 0
spr_flags db 0
spr_row dw 0
spr_col dw 0
spr_line dw 0
spr_world_x dw 0
plot_x dw 0
text_x dw 0
text_y dw 0
text_color db 0
first_col dw 0
; =============================================================================

; =============================================================================
; OWNER: S1  |  SLOT: S1-C6
; Off-screen frame, map and tile drawing, camera (Modules 2, 3, 6)
; -----------------------------------------------------------------------------
; Off-screen frame, world, actors, HUD, and screens (Modules 3, 5, 13, 14)
; -----------------------------------------------------------------------------

; Name: DrawFrame
; Purpose: clear/draw off-screen, then perform one full-screen REP MOVSW blit.
Inputs: game state and ES=buffer. Output: VGA frame; DS restored, ES=buffer.
draw_frame:
    push ax
    push cx
    push si
    push di
    cld
    xor di,di
    mov ax,0909h               ; sky blue, palette colour 0 is transparent
    mov cx,32000
    rep stosw
    mov di,192*320
    xor ax,ax
    mov cx,1280
    rep stosw
    cmp byte [game_state],TITLE
    je .title
    cmp byte [game_state],LIFELOST
    je .life
    cmp byte [game_state],COMPLETE
    je .complete
    cmp byte [game_state],GAMEOVER
    je .over
    call draw_map
    call draw_coin_pop
    call draw_enemies
    call draw_mushroom
    call draw_mario
    call draw_hud
    cmp byte [game_state],PAUSED
    je .pause
    jmp .blit
.title:
    call draw_title
    jmp .blit
.life:
    call draw_life_lost
    jmp .blit
.complete:
    call draw_complete
    jmp .blit
.over:
    call draw_game_over
    jmp .blit
.pause:
    call draw_pause
.blit:
    mov ax,ds
    mov [cs:code_seg],ax
    mov ax,es
    mov ds,ax
    mov ax,0A000h
    mov es,ax
    xor si,si
    xor di,di
    mov cx,32000
    rep movsw
    mov ax,[cs:code_seg]
    mov ds,ax
    mov ax,[buffer_seg]
    mov es,ax
    pop di
    pop si
    pop cx
    pop ax
    ret

; Name: DrawMap. Purpose: draw 20 full columns plus one partial column.
; Inputs: camera/working map. Output: frame buffer. Preserves all registers.
draw_map:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov ax,[camera_x]
    shr ax,1
    shr ax,1
    shr ax,1
    shr ax,1
    mov [first_col],ax
    mov ax,[camera_x]
    and ax,15
    neg ax
    mov [tile_screen_x],ax
    mov word [tile_col_count],0
.column:
    mov ax,[first_col]
    add ax,[tile_col_count]
    cmp ax,60
    jae .done
    mov [tile_world_col],ax
    mov word [tile_row],1
.row:
    mov ax,[tile_row]
    mov bx,60
    mul bx
    add ax,[tile_world_col]
    mov si,ax
    mov al,[working_map+si]
    mov [tile_code],al
    mov ax,[tile_row]
    shl ax,1
    shl ax,1
    shl ax,1
    shl ax,1
    mov [tile_screen_y],ax
    xor ax,ax
    mov al,[tile_code]
    push word [tile_row]
    push ax
    push word [tile_screen_y]
    push word [tile_screen_x]
    call draw_tile
    inc word [tile_row]
    cmp word [tile_row],12
    jb .row
    add word [tile_screen_x],16
    inc word [tile_col_count]
    cmp word [tile_col_count],21
    jb .column
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; Name: DrawTile
; Purpose: draw one map tile into the off-screen frame buffer.
; Inputs: screen x, screen y, tile code and map row on the stack.
; Output: none.  Preserves AX,BX,CX,DX,SI,DI,BP.
draw_tile:
    push bp
    mov bp,sp
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov ax,[bp+4]
    mov [tile_screen_x],ax
    mov ax,[bp+6]
    mov [tile_screen_y],ax
    mov ax,[bp+8]
    mov [tile_code],al
    mov ax,[bp+10]
    mov [tile_row],ax
    cmp byte [tile_code],SKY
    jne .not_sky
    jmp .done
.not_sky:
    cmp byte [tile_code],COIN
    jne .not_coin
    jmp .coin
.not_coin:
    cmp byte [tile_code],FLAG
    jne .not_flag
    jmp .flag
.not_flag:
    cmp byte [tile_code],GROUND
    je .ground
    cmp byte [tile_code],BRICK
    jne .check_qcoin
    jmp .brick
.check_qcoin:
    cmp byte [tile_code],QCOIN
    jne .check_qmush
    jmp .question
.check_qmush:
    cmp byte [tile_code],QMUSH
    jne .check_empty
    jmp .question
.check_empty:
    cmp byte [tile_code],EMPTY
    jne .check_stair
    jmp .empty
.check_stair:
    cmp byte [tile_code],STAIR
    jne .pipe
    jmp .stair
.pipe:
    ; all pipe pieces are green with darker outlines
    mov ax,2
    push ax
    push word 16
    push word 16
    push word [tile_screen_y]
    push word [tile_screen_x]
    call fill_rect
    mov ax,[tile_screen_x]
    add ax,2
    mov bx,[tile_screen_y]
    mov cx,12
    mov dx,16
    mov si,10
    push si
    push dx
    push cx
    push bx
    push ax
    call fill_rect
    jmp .done
.ground:
    mov ax,6
    push ax
    push word 16
    push word 16
    push word [tile_screen_y]
    push word [tile_screen_x]
    call fill_rect
    mov ax,[tile_screen_x]
    mov bx,[tile_screen_y]
    mov cx,16
    mov dx,3
    mov si,2
    push si
    push dx
    push cx
    push bx
    push ax
    call fill_rect
    jmp .done
.brick:
    mov ax,42
    push ax
    push word 16
    push word 16
    push word [tile_screen_y]
    push word [tile_screen_x]
    call fill_rect
    mov ax,[tile_screen_x]
    mov bx,[tile_screen_y]
    add bx,7
    mov cx,16
    mov dx,2
    mov si,6
    push si
    push dx
    push cx
    push bx
    push ax
    call fill_rect
    jmp .done
.question:
    mov ax,44
    push ax
    push word 16
    push word 16
    push word [tile_screen_y]
    push word [tile_screen_x]
    call fill_rect
    mov ax,[tile_screen_x]
    add ax,5
    mov bx,[tile_screen_y]
    add bx,4
    mov cx,6
    mov dx,8
    mov si,15
    push si
    push dx
    push cx
    push bx
    push ax
    call fill_rect
    jmp .done
.empty:
    mov ax,8
    push ax
    push word 16
    push word 16
    push word [tile_screen_y]
    push word [tile_screen_x]
    call fill_rect
    jmp .done
.stair:
    mov ax,43
    push ax
    push word 16
    push word 16
    push word [tile_screen_y]
    push word [tile_screen_x]
    call fill_rect
    jmp .done
.coin:
    push word 0
    push word sprite_coin
    push word [tile_screen_y]
    push word [tile_screen_x]
    call draw_sprite
    jmp .done
.flag:
    mov ax,[tile_screen_x]
    add ax,7
    mov bx,[tile_screen_y]
    mov cx,2
    mov dx,16
    mov si,15
    push si
    push dx
    push cx
    push bx
    push ax
    call fill_rect
    cmp word [tile_row],2
    jne .done
    mov ax,[tile_screen_x]
    sub ax,1
    mov bx,[tile_screen_y]
    add bx,2
    mov cx,8
    mov dx,5
    mov si,2
    push si
    push dx
    push cx
    push bx
    push ax
    call fill_rect
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    pop bp
    ret 8

update_camera:
    ; Inputs: Mario world x/current camera. Output: nondecreasing clamped camera.
    ; Preserves AX.
    push ax
    call get_mario_x
    sub ax,160
    jle .done
    cmp ax,640
    jbe .compare
    mov ax,640
.compare:
    cmp ax,[camera_x]
    jbe .done
    mov [camera_x],ax
.done:
    pop ax
    ret

camera_x dw 0
tile_screen_x dw 0
tile_screen_y dw 0
tile_col_count dw 0
tile_world_col dw 0
tile_row dw 0
tile_code db 0
; =============================================================================

; =============================================================================
; OWNER: S2  |  SLOT: S2-C1
; Hero coordinate accessors and 8.8 fixed-point hero state (Module 9)
get_mario_x:
    ; Input: none. Output: AX whole-pixel world x. Other registers preserved.
    mov ax,[mario_x]
    mov al,ah
    mov ah,[mario_x+2]
    ret
get_mario_y:
    ; Input: none. Output: AX whole-pixel feet y. Other registers preserved.
    mov ax,[mario_y]
    mov al,ah
    mov ah,[mario_y+2]
    ret
set_mario_x:
    ; Input: whole-pixel x on stack. Output: mario_x updated. Preserves AX,BP.
    push bp
    mov bp,sp
    push ax
    mov ax,[bp+4]
    mov byte [mario_x],0
    mov [mario_x+1],al
    mov [mario_x+2],ah
    pop ax
    pop bp
    ret 2
set_mario_y:
    ; Input: whole-pixel feet y on stack. Output: mario_y updated. Preserves AX,BP.
    push bp
    mov bp,sp
    push ax
    mov ax,[bp+4]
    mov byte [mario_y],0
    mov [mario_y+1],al
    mov [mario_y+2],ah
    pop ax
    pop bp
    ret 2
get_mario_top:
    ; Input: current HP/feet. Output: AX top y. Other registers preserved.
    call get_mario_y
    cmp byte [hp],1
    je .small
    sub ax,32
    ret
.small:
    sub ax,16
    ret

mario_x dd 0
mario_y dd 0
vx dw 0
vy dw 0
hp db 1
on_ground db 1
facing db 1
; =============================================================================

; =============================================================================
; OWNER: S2  |  SLOT: S2-C2
; Hero movement and physics: update_mario (Module 9)
;; -----------------------------------------------------------------------------
; Hero movement and tile collisions (Modules 9 and 10)
; -----------------------------------------------------------------------------

; Module 9. Hero movement uses signed 8.8 velocity and 32-bit 8.8
; position. Constants below are the Appendix A.5 values scaled for 18.2 Hz.
update_mario:
    ; Inputs: held/event keys and current physics state. Output: Mario state.
   ;  Preserves AX,BX,CX,DX,SI.
    push ax
    push bx
    push cx
    push dx
    push si
    call get_mario_y
    mov [prev_feet],ax
    mov ax,[vx]
    mov bl,[key_state+LEFT]
    or bl,[key_event+LEFT]
    je .check_right
    mov bl,[key_state+RIGHT]
    or bl,[key_event+RIGHT]
    jne .friction
    sub ax,87
    mov byte [facing],0
    jmp .limit
.check_right:
    mov bl,[key_state+RIGHT]
    or bl,[key_event+RIGHT]
    je .friction
    add ax,87
    mov byte [facing],1
    jmp .limit
.friction:
    cmp ax,0
    jg .slow_pos
    jl .slow_neg
    jmp .limit
.slow_pos:
    sub ax,43
    jns .limit
    xor ax,ax
    jmp .limit
.slow_neg:
    add ax,43
    js .limit
    xor ax,ax
.limit:
    mov bx,633
    mov cl,[key_state+SHIFT]
    or cl,[key_event+SHIFT]
    je .clamp
    mov bx,1266
.clamp:
    cmp ax,bx
    jle .low
    mov ax,bx
.low:
    neg bx
    cmp ax,bx
    jge .save_vx
    mov ax,bx
.save_vx:
    mov [vx],ax
    cmp byte [on_ground],0
    je .air
    mov bl,[key_state+SPACE]
    or bl,[key_event+SPACE]
    je .air
    mov word [vy],0F6EFh
    mov byte [on_ground],0
.air:
    mov ax,[vy]
    mov bl,[key_state+SPACE]
    or bl,[key_event+SPACE]
    jne .gravity
    cmp ax,0FCB4h
    jge .gravity
    mov ax,0FCB4h
.gravity:
    add ax,174
    cmp ax,1688
    jle .save_vy
    mov ax,1688
.save_vy:
    mov [vy],ax
    ; horizontal move, then constrain the actor to the map and camera
    mov ax,[vx]
    cwd
    add [mario_x],ax
    adc [mario_x+2],dx
    call get_mario_x
    cmp ax,[camera_x]
    jge .right_edge
    mov ax,[camera_x]
    push ax
    call set_mario_x
    mov word [vx],0
.right_edge:
    cmp ax,944
    jle .horizontal_collision
    mov ax,944
    push ax
    call set_mario_x
    mov word [vx],0
.horizontal_collision:
    call collide_horizontal
    ; leaving a ledge removes ground support before vertical movement
    call get_mario_x
    add ax,8
    push ax
    call get_mario_y
    mov bx,ax
    inc bx
    pop ax
    push bx
    push ax
    call get_tile
    xor ah,ah
    push ax
    call tile_solid
    or al,al
    jnz .vertical
    mov byte [on_ground],0
.vertical:
    mov ax,[vy]
    cwd
    add [mario_y],ax
    adc [mario_y+2],dx
    call collide_vertical
    call get_mario_y
    cmp ax,192
    jl .done
    mov byte [pit_death],1
    call begin_death
.done:
    mov byte [key_event+LEFT],0
    mov byte [key_event+RIGHT],0
    mov byte [key_event+SHIFT],0
    mov byte [key_event+SPACE],0
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

prev_feet dw 0

; =============================================================================

; =============================================================================
; OWNER: S2  |  SLOT: S2-C3
; Tile collision: collide_horizontal, collide_vertical (Module 10)
; Module 10. Horizontal tile collision tests top and feet at leading edge.
collide_horizontal:
   ; Inputs: Mario position/vx. Output: wall response. Preserves AX,BX,SI.
    push ax
    push bx
    push si
    cmp word [vx],0
    je .done
    call get_mario_x
    cmp word [vx],0
    jl .left
    add ax,13
    jmp .sample
.left:
    add ax,2
.sample:
    mov [sample_x],ax
    call get_mario_top
    inc ax
    mov bx,ax
    mov ax,[sample_x]
    push bx
    push ax
    call get_tile
    xor ah,ah
    push ax
    call tile_solid
    or al,al
    jnz .wall
    call get_mario_y
    dec ax
    mov bx,ax
    mov ax,[sample_x]
    push bx
    push ax
    call get_tile
    xor ah,ah
    push ax
    call tile_solid
    or al,al
    jz .done
.wall:
    mov ax,[sample_x]
    and ax,0FFF0h
    cmp word [vx],0
    jl .fix_left
    sub ax,14
    jmp .fix
.fix_left:
    add ax,14
.fix:
    push ax
    call set_mario_x
    mov word [vx],0
.done:
    pop si
    pop bx
    pop ax
    ret

collide_vertical:
    ; Inputs: Mario position/vy. Output: floor/head response. Preserves AX,BX,SI.
    push ax
    push bx
    push si
    cmp word [vy],0
    jl .head
    call get_mario_y
    mov [sample_y],ax
    mov bx,ax
    call get_mario_x
    add ax,3
    push bx
    push ax
    call get_tile
    xor ah,ah
    push ax
    call tile_solid
    or al,al
    jnz .land
    mov bx,[sample_y]
    call get_mario_x
    add ax,12
    push bx
    push ax
    call get_tile
    xor ah,ah
    push ax
    call tile_solid
    or al,al
    jz .done
.land:
    mov ax,[sample_y]
    and ax,0FFF0h
    push ax
    call set_mario_y
    mov word [vy],0
    mov byte [on_ground],1
    mov byte [stomp_chain],0
    jmp .exit
.head:
    call get_mario_top
    mov bx,ax
    call get_mario_x
    add ax,8
    push bx
    push ax
    call get_tile
    push ax
    xor ah,ah
    push ax
    call tile_solid
    or al,al
    jz .no_head
    pop ax
    push bx
    push ax
    push si
    call hit_block
    mov ax,bx
    and ax,0FFF0h
    add ax,16
    cmp byte [hp],1
    je .small
    add ax,32
    jmp .head_fix
.small:
    add ax,16
.head_fix:
    push ax
    call set_mario_y
    mov word [vy],0
    jmp .exit
.no_head:
    pop ax
.done:
.exit:
    pop si
    pop bx
    pop ax
    ret

sample_x dw 0
sample_y dw 0

; =============================================================================

; =============================================================================
; OWNER: S2  |  SLOT: S2-C4
; Blocks and coins: hit_block, collect_coins, update_coin_pop (Module 6)
; -----------------------------------------------------------------------------
; Blocks, coins, game clock, and camera (Modules 6, 8, 12)
; -----------------------------------------------------------------------------

; Name: HitBlock
; Purpose: apply the brick, coin-block or mushroom-block rule.
; Inputs: map index, tile code and head y on the stack.  Output: none.
; Preserves: AX,BX,CX,DX,SI,BP.
hit_block:
    push bp
    mov bp,sp
    push ax
    push bx
    push cx
    push dx
    push si
    mov si,[bp+4]
    mov ax,[bp+6]
    mov bx,[bp+8]
    cmp si,0FFFFh
    je .done
    cmp al,BRICK
    jne .coin
    cmp byte [hp],2
    jne .done
    mov byte [working_map+si],SKY
    push word 50
    call add_score
    jmp .done
.coin:
    cmp al,QCOIN
    jne .mushroom
    mov byte [working_map+si],EMPTY
    ; Record a short visible coin pop above the used block.
    mov ax,si
    xor dx,dx
    mov bx,60
    div bx
    shl ax,4
    mov [coin_pop_y],ax
    mov ax,dx
    shl ax,4
    mov [coin_pop_x],ax
    mov byte [coin_pop_active],1
    mov byte [coin_pop_timer],0
    call add_coin
    jmp .done
.mushroom:
    cmp al,QMUSH
    jne .done
    mov byte [working_map+si],EMPTY
    mov ax,si
    xor dx,dx
    mov bx,60
    div bx
    shl ax,4
    sub ax,16
    mov [mush_y],ax
    mov ax,dx
    shl ax,4
    mov [mush_x],ax
    mov byte [mush_active],1
    mov byte [mush_dir],1
.done:
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    pop bp
    ret 6

collect_coins:
    ; Inputs: Mario position. Output: overlapped map coins collected.
    ; Preserves AX,BX.
    push ax
    push bx
    call get_mario_x
    add ax,8
    mov [sample_x],ax
    call get_mario_top
    add ax,8
    mov bx,ax
    mov ax,[sample_x]
    push bx
    push ax
    call collect_coin_at
    call get_mario_y
    sub ax,4
    mov bx,ax
    mov ax,[sample_x]
    push bx
    push ax
    call collect_coin_at
    pop bx
    pop ax
    ret
collect_coin_at:
    ; Inputs: world x and y on stack. Output: map/score/coins updated.
    ; Preserves AX,BX,SI,BP.
    push bp
    mov bp,sp
    push ax
    push bx
    push si
    mov ax,[bp+4]
    mov bx,[bp+6]
    push bx
    push ax
    call get_tile
    cmp al,COIN
    jne .done
    mov byte [working_map+si],SKY
    call add_coin
.done:
    pop si
    pop bx
    pop ax
    pop bp
    ret 4

; Name: UpdateCoinPop. Purpose: time the visible coin released by a block.
; Inputs: coin-pop state. Output: timer/removal. Preserves AX.
update_coin_pop:
    push ax
    cmp byte [coin_pop_active],0
    je .done
    inc byte [coin_pop_timer]
    cmp byte [coin_pop_timer],32
    jb .done
    mov byte [coin_pop_active],0
.done:
    pop ax
    ret

coin_pop_active db 0
coin_pop_timer db 0
coin_pop_x dw 0
coin_pop_y dw 0

; =============================================================================

; =============================================================================
; OWNER: S2  |  SLOT: S2-C5
; Entity collision: overlap_entity, resolve_entities (Module 12)
; Name: OverlapEntity
; Purpose: test Mario's centred 12-pixel hitbox against a 16x16 entity.
; Inputs: hero x, hero top, entity x, entity y on the stack.
; Output: AL=1 for overlap, otherwise 0.  Preserves BX,CX,DX,BP.
overlap_entity:
    push bp
    mov bp,sp
    push bx
    push cx
    push dx
    mov ax,[bp+4]
    add ax,2
    mov bx,[bp+6]
    mov cx,[bp+8]
    mov dx,[bp+10]
    cmp ax,cx
    jg .first_right
    add ax,12
    cmp ax,cx
    jle .no
    jmp .vertical
.first_right:
    add cx,16
    cmp cx,ax
    jle .no
.vertical:
    cmp bx,dx
    jg .first_below
    cmp byte [hp],2
    jne .small
    add bx,32
    jmp .check_down
.small:
    add bx,16
.check_down:
    cmp bx,dx
    jle .no
    jmp .yes
.first_below:
    add dx,16
    cmp dx,bx
    jle .no
.yes:
    mov al,1
    jmp .done
.no:
    xor al,al
.done:
    pop dx
    pop cx
    pop bx
    pop bp
    ret 8

resolve_entities:
    ; Inputs: Mario, enemy and mushroom records. Output: ordered collision results.
    ; Preserves AX,BX,CX,DX,SI.
    push ax
    push bx
    push cx
    push dx
    push si
    mov si,enemies
    mov cx,6
.loop:
    push cx
    cmp byte [si+7],3
    je .next
    cmp byte [si+7],2
    je .next
    cmp byte [si+10],0
    je .next
    call get_mario_x
    mov bx,ax
    call get_mario_top
    xchg ax,bx
    mov cx,[si]
    mov dx,[si+2]
    push dx
    push cx
    push bx
    push ax
    call overlap_entity
    or al,al
    jz .next
    cmp byte [si+7],1
    jne .check_stomp
    push si
    call kick_shell
    jmp .next
.check_stomp:
    cmp byte [si+7],4
    jne .stomp
    cmp byte [si+9],0
    jne .next
.stomp:
    cmp word [vy],0
    jle .hurt
    mov ax,[si+2]
    add ax,8
    cmp [prev_feet],ax
    jg .hurt
    push si
    call stomp_enemy
    jmp .next
.hurt:
    cmp word [invuln],0
    jne .next
    cmp byte [hp],2
    jne .die
    mov byte [hp],1
    mov word [invuln],36
    jmp .next
.die:
    mov byte [pit_death],0
    call begin_death
.next:
    add si,12
    pop cx
    dec cx
    jz .enemy_done
    jmp .loop
.enemy_done:
    cmp byte [mush_active],0
    je .done
    call get_mario_x
    mov bx,ax
    call get_mario_top
    xchg ax,bx
    mov cx,[mush_x]
    mov dx,[mush_y]
    push dx
    push cx
    push bx
    push ax
    call overlap_entity
    or al,al
    jz .done
    mov byte [mush_active],0
    mov byte [hp],2
    push word 1000
    call add_score
.done:
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret


; =============================================================================


; -----------------------------------------------------------------------------
; Original sprite artwork and initial enemy records (Modules 4 and 11)
; -----------------------------------------------------------------------------

; Original 16x16 sprite artwork. A dot is transparent.
; =============================================================================
; OWNER: S2  |  SLOT: S2-C6
; Hero drawing and hero sprite artwork (Modules 4, 9)
draw_mario:
    ; Name: DrawMario. Purpose: select form/pose/blink and draw Mario.
    ; Inputs: Mario state. Output: frame buffer. Preserves AX,BX,SI.
    push ax
    push bx
    push si
    cmp byte [game_state],DYING
    jne .blink
    ; upward hop then fall, or straight fall for a pit death
    cmp byte [pit_death],0
    jne .blink
.blink:
    cmp word [invuln],0
    je .visible
    test word [ticks],1
    jz .visible
    jmp .done
.visible:
    call get_mario_x
    sub ax,[camera_x]
    mov [spr_world_x],ax
    call get_mario_top
    cmp byte [game_state],DYING
    jne .normal_y
    cmp byte [pit_death],0
    jne .pit_y
    mov bx,[state_timer]
    cmp bx,12
    ja .fall_y
    shl bx,1
    shl bx,1
    sub ax,bx
    jmp .normal_y
.fall_y:
    sub bx,12
    shl bx,1
    shl bx,1
    shl bx,1
    sub ax,48
    add ax,bx
.pit_y:
    add ax,[state_timer]
.normal_y:
    mov bx,0
    cmp byte [facing],1
    je .sprite
    inc bx
.sprite:
    mov si,sprite_mario
    cmp byte [on_ground],0
    je .jump
    cmp word [vx],0
    je .form
    mov si,sprite_run
    jmp .form
.jump:
    mov si,sprite_jump
.form:
    cmp byte [hp],2
    jne .draw
    or bx,2
    mov si,sprite_super_stand
    cmp byte [on_ground],0
    je .super_jump
    cmp word [vx],0
    je .draw
    mov si,sprite_super_run
    jmp .draw
.super_jump:
    mov si,sprite_super_jump
.draw:
    push bx
    push si
    push ax
    push word [spr_world_x]
    call draw_sprite
.done:
    pop si
    pop bx
    pop ax
    ret

; Name: DrawCoinPop. Purpose: draw the released coin rising then falling.
; Inputs: coin-pop/camera state. Output: frame buffer. Preserves AX,BX,DX.
draw_coin_pop:
    push ax
    push bx
    push dx
    cmp byte [coin_pop_active],0
    je .done
    mov ax,[coin_pop_x]
    sub ax,[camera_x]
    mov bx,[coin_pop_y]
    xor dx,dx
    mov dl,[coin_pop_timer]
    cmp dl,16
    jbe .rising
    mov dh,32
    sub dh,dl
    mov dl,dh
.rising:
    xor dh,dh
    sub bx,dx
    push word 0
    push word sprite_coin
    push bx
    push ax
    call draw_sprite
.done:
    pop dx
    pop bx
    pop ax
    ret

sprite_mario:
    db '....RRRRRR......'
    db '...RRRRRRRR.....'
    db '...DDSSSD.......'
    db '..DSDSSSDSS.....'
    db '..DSDDSSSDSS....'
    db '..DDSSSSDD......'
    db '....SSSSSS......'
    db '...RBRRRBR......'
    db '..RRBRRRRBR.....'
    db '.RRRBBBBBBRR....'
    db '.SSBBBBBBBBSS...'
    db '...BBBBBBBB.....'
    db '...BBB..BBB.....'
    db '..DDD....DDD....'
    db '.DDDD....DDDD...'
    db '................'
sprite_jump:
    db '....RRRRRR......'
    db '...RRRRRRRR.....'
    db '...DDSSSD.......'
    db '..DSDSSSDSS.....'
    db '..DSDDSSSDSS....'
    db '..DDSSSSDD......'
    db '....SSSSSS......'
    db '.SSRBRRRBRSS....'
    db '.SSRBRRRRBRSS...'
    db '..RRBBBBBBRR....'
    db '...BBBBBBBB.....'
    db '...BBBBBBBB.....'
    db '..BBB....BBB....'
    db '.DDD......DDD...'
    db 'DDD........DDD..'
    db '................'
sprite_run:
    db '....RRRRRR......'
    db '...RRRRRRRR.....'
    db '...DDSSSD.......'
    db '..DSDSSSDSS.....'
    db '..DSDDSSSDSS....'
    db '..DDSSSSDD......'
    db '....SSSSSS......'
    db '..SRBRRRBR......'
    db '.SSRBRRRRBR.....'
    db '.RRRBBBBBBR.....'
    db '...BBBBBBBB.....'
    db '...BBBBBBBB.....'
    db '..BBB...BBB.....'
    db '.DDD...DDD......'
    db 'DDDD....DDDD....'
    db '................'
sprite_super_stand:
    db '....RRRRRR......'
    db '...RRRRRRRR.....'
    db '..RRRRRRRRRR....'
    db '..DDSSSSDD......'
    db '.DSDSSSSDS......'
    db '.DSDDSSSDSS.....'
    db '..DDSSSSDD......'
    db '...SSSSSSSS.....'
    db '....SSSSSS......'
    db '..RRRRRRRRRR....'
    db '.RRRRRRRRRRRR...'
    db '.RRBRRRRRBRRR...'
    db '.SSRBRRRRBRSS...'
    db '..RRRRRRRRRR....'
    db '..RRBBBBBBRR....'
    db '...BBBBBBBB.....'
    db '...BBBBBBBB.....'
    db '...BBBBBBBB.....'
    db '...BBBBBBBB.....'
    db '..BBBBBBBBBB....'
    db '..BBBBBBBBBB....'
    db '...BBBBBBBB.....'
    db '...BBB..BBB.....'
    db '...BBB..BBB.....'
    db '...BBB..BBB.....'
    db '...BBB..BBB.....'
    db '..BBBB..BBBB....'
    db '..BBBB..BBBB....'
    db '..DDDD..DDDD....'
    db '.DDDDD..DDDDD...'
    db '.DDDDD..DDDDD...'
    db '................'
sprite_super_run:
    db '....RRRRRR......'
    db '...RRRRRRRR.....'
    db '..RRRRRRRRRR....'
    db '..DDSSSSDD......'
    db '.DSDSSSSDS......'
    db '.DSDDSSSDSS.....'
    db '..DDSSSSDD......'
    db '...SSSSSSSS.....'
    db '....SSSSSS......'
    db '.SRRRRRRRRRR....'
    db '.SRRRRRRRRRRR...'
    db '.SRBRRRRRBRRR...'
    db '..RBRRRRRBRSS...'
    db '..RRRRRRRRRR....'
    db '..RRBBBBBBRR....'
    db '...BBBBBBBB.....'
    db '...BBBBBBBB.....'
    db '...BBBBBBBB.....'
    db '...BBBBBBBB.....'
    db '..BBBBBBBBBB....'
    db '..BBBBBBBBBB....'
    db '...BBBBBBBB.....'
    db '...BBB..BBB.....'
    db '...BBB...BBB....'
    db '...BBB....BBB...'
    db '..BBBB....BBBB..'
    db '..BBBB.....BBB..'
    db '..DDDD......DDD.'
    db '.DDDDD......DDD.'
    db '.DDDDD..........'
    db '................'
    db '................'
sprite_super_jump:
    db '....RRRRRR......'
    db '...RRRRRRRR.....'
    db '..RRRRRRRRRR....'
    db '..DDSSSSDD......'
    db '.DSDSSSSDS......'
    db '.DSDDSSSDSS.....'
    db '..DDSSSSDD......'
    db '...SSSSSSSS.....'
    db '....SSSSSS......'
    db '.SSRRRRRRRRSS...'
    db '.SSRRRRRRRRSS...'
    db '..RRRRRRRRRR....'
    db '..RRRRRRRRRR....'
    db '..RRRRRRRRRR....'
    db '..RRBBBBBBRR....'
    db '...BBBBBBBB.....'
    db '...BBBBBBBB.....'
    db '...BBBBBBBB.....'
    db '...BBBBBBBB.....'
    db '..BBBBBBBBBB....'
    db '..BBBBBBBBBB....'
    db '...BBBBBBBB.....'
    db '...BBB..BBB.....'
    db '..BBBB..BBBB....'
    db '.BBBB....BBBB...'
    db '.BBBB....BBBB...'
    db '..BBB....BBB....'
    db '..DDD....DDD....'
    db '.DDDD....DDDD...'
    db 'DDDD......DDDD..'
    db '................'
    db '................'

; =============================================================================

; =============================================================================
; OWNER: S3  |  SLOT: S3-C1
; Score and lives: add_score, add_coin, add_life (Module 13)

; -----------------------------------------------------------------------------
; Score, lives, map access, and hero coordinates (Modules 3, 9, 13)
; -----------------------------------------------------------------------------

; Name: AddScore
; Purpose: add an unsigned event value to the 32-bit score and clamp it.
; Input: points word on the stack.  Output: none.
; Preserves: AX, DX, BP.
add_score:
    push bp
    mov bp,sp
    push ax
    push dx
    mov ax,[bp+4]
    xor dx,dx
    add [score_lo],ax
    adc [score_hi],dx
    cmp word [score_hi],000Fh
    ja .clamp
    jb .done
    cmp word [score_lo],0423Fh
    jbe .done
.clamp:
    mov word [score_hi],000Fh
    mov word [score_lo],0423Fh
.done:
    pop dx
    pop ax
    pop bp
    ret 2
add_coin:
    ; Inputs: none. Output: coin/score/life data updated. Preserves AX,DX.
    push ax
    push dx
    inc byte [coin_count]
    push word 200
    call add_score
    cmp byte [coin_count],100
    jb .done
    mov byte [coin_count],0
    call add_life
.done:
    pop dx
    pop ax
    ret
add_life:
    ; Inputs: none. Output: lives incremented up to 99. Preserves registers.
    cmp byte [lives],99
    jae .done
    inc byte [lives]
.done:
    ret

score_lo dw 0
score_hi dw 0
coin_count db 0
lives db 3
; =============================================================================

; =============================================================================
; OWNER: S3  |  SLOT: S3-C2
; Decimal conversion and HUD drawing (Module 13)
; Name: ScoreToText. Purpose: convert 32-bit score to six decimal digits.
; Inputs: binary score. Output: num_text. Preserves AX,BX,CX,DX,DI.
score_to_text:
    push ax
    push bx
    push cx
    push dx
    push di
    mov ax,[score_lo]
    mov [number_lo],ax
    mov ax,[score_hi]
    mov [number_hi],ax
    mov bx,10
    mov cx,6
.digit:
    xor dx,dx
    mov ax,[number_hi]
    div bx
    mov [number_hi],ax
    mov ax,[number_lo]
    div bx
    mov [number_lo],ax
    push dx
    loop .digit
    mov di,num_text
    mov cx,6
.write:
    pop dx
    add dl,'0'
    mov [di],dl
    inc di
    loop .write
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    ret
two_digit_text:
    ; Input: value word on stack. Output: small_num. Preserves registers.
    push bp
    mov bp,sp
    push ax
    push bx
    push cx
    push dx
    push di
    mov ax,[bp+4]
    mov bx,10
    mov cx,2
.digit:
    xor dx,dx
    div bx
    push dx
    loop .digit
    mov di,small_num
    mov cx,2
.write:
    pop dx
    add dl,'0'
    mov [di],dl
    inc di
    loop .write
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    pop bp
    ret 2
three_digit_text:
    ; Input: value word on stack. Output: time_num. Preserves registers.
    push bp
    mov bp,sp
    push ax
    push bx
    push cx
    push dx
    push di
    mov ax,[bp+4]
    mov bx,10
    mov cx,3
.digit:
    xor dx,dx
    div bx
    push dx
    loop .digit
    mov di,time_num
    mov cx,3
.write:
    pop dx
    add dl,'0'
    mov [di],dl
    inc di
    loop .write
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    pop bp
    ret 2
five_digit_text:
    ; Input: value word on stack. Output: bonus_num. Preserves registers.
    push bp
    mov bp,sp
    push ax
    push bx
    push cx
    push dx
    push di
    mov ax,[bp+4]
    mov bx,10
    mov cx,5
.digit:
    xor dx,dx
    div bx
    push dx
    loop .digit
    mov di,bonus_num
    mov cx,5
.write:
    pop dx
    add dl,'0'
    mov [di],dl
    inc di
    loop .write
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    pop bp
    ret 2

draw_hud:
    ; Name: DrawHUD. Purpose: draw all fixed HUD fields every frame.
    ; Inputs: score/coins/time/lives/HP. Output: frame buffer. Preserves AX.
    push ax
    push word 8
    push word 16
    push word 320
    push word 0
    push word 0
    call fill_rect
    push word 14
    push word str_score
    push word 1
    push word 0
    call draw_text
    call score_to_text
    push word 15
    push word num_text
    push word 8
    push word 0
    call draw_text
    push word 14
    push word str_coins
    push word 1
    push word 57
    call draw_text
    mov al,[coin_count]
    xor ah,ah
    push ax
    call two_digit_text
    push word 15
    push word small_num
    push word 8
    push word 57
    call draw_text
    push word 14
    push word str_world
    push word 1
    push word 121
    call draw_text
    push word 15
    push word str_worldnum
    push word 8
    push word 121
    call draw_text
    push word 14
    push word str_time
    push word 1
    push word 177
    call draw_text
    mov ax,[time_left]
    push ax
    call three_digit_text
    push word 15
    push word time_num
    push word 8
    push word 177
    call draw_text
    push word 14
    push word str_lives
    push word 1
    push word 225
    call draw_text
    mov al,[lives]
    xor ah,ah
    push ax
    call two_digit_text
    push word 15
    push word small_num
    push word 8
    push word 233
    call draw_text
    push word 14
    push word str_health
    push word 1
    push word 289
    call draw_text
    push word 4
    push word str_heart
    push word 8
    push word 281
    call draw_text
    mov ax,8
    cmp byte [hp],2
    jne .second
    mov ax,4
.second:
    push ax
    push word str_heart
    push word 8
    push word 297
    call draw_text
    pop ax
    ret

number_lo dw 0
number_hi dw 0
num_text db '000000',0
small_num db '00',0
time_num db '300',0
bonus_num db '00000',0
str_score db 'SCORE',0
str_coins db 'COINS X',0
str_world db 'WORLD',0
str_worldnum db '1-1',0
str_time db 'TIME',0
str_lives db 'LIVES X',0
str_health db 'HP',0
str_heart db 3,0
; =============================================================================

; =============================================================================
; OWNER: S3  |  SLOT: S3-C3
; Game states, menus, restart: dispatch_state, state_*, reset_level (Modules 14, 15)
; Name: ResetLevel
; Purpose: restore map, actors, clock, health and camera for a new life.
; Inputs/outputs: none except game state data. Preserves all registers and ES.
reset_level:
    push es
    push ax
    push cx
    push si
    push di
    cld
    mov ax,ds
    mov es,ax
    mov si,original_map
    mov di,working_map
    mov cx,720
    rep movsb
    mov word [mario_x],02000h ; 32.0 fixed
    mov word [mario_x+2],0
    mov word [mario_y],0A000h ; feet at y=160
    mov word [vx],0
    mov word [vy],0
    mov word [camera_x],0
    mov byte [hp],1
    mov byte [on_ground],1
    mov byte [facing],1
    mov byte [stomp_chain],0
    mov word [invuln],0
    mov word [time_left],300
    mov word [time_bonus],0
    mov word [clock_accum],0
    mov word [state_timer],0
    mov byte [mush_active],0
    mov word [mush_frac],0
    mov byte [coin_pop_active],0
    mov byte [coin_pop_timer],0
    mov di,enemy_frac
    mov cx,6
    xor ax,ax
    rep stosw
    mov si,enemy_initial
    mov di,enemies
    mov cx,6*12
    rep movsb
    pop di
    pop si
    pop cx
    pop ax
    pop es
    ret

; Name: NewGame
; Purpose: reset score, coins and lives, then start a fresh level.
; Inputs/outputs: none except game data. Preserves all registers.
new_game:
    mov word [score_lo],0
    mov word [score_hi],0
    mov byte [coin_count],0
    mov byte [lives],3
    call reset_level
    mov byte [game_state],PLAYING
    ret

; -----------------------------------------------------------------------------
; State machine, menus, death, and win sequence (Modules 14 and 15)
; -----------------------------------------------------------------------------

; Name: DispatchState
; Purpose: call the handler selected by the state jump table.
; Inputs: game_state. Output: state-specific data changes. Preserves BX.
dispatch_state:
    push bx
    xor bx,bx
    mov bl,[game_state]
    shl bx,1
    call word [state_table+bx]
    pop bx
    ret
; Name: StateTitle. Purpose: process title selection. Inputs: key tables.
; Output: menu/state changes. Preserves AX.
state_title:
    push ax
    push word UP
    call key_pressed
    or al,al
    jz .down
    xor byte [menu_choice],1
.down:
    push word DOWN
    call key_pressed
    or al,al
    jz .enter
    xor byte [menu_choice],1
.enter:
    push word ENTER
    call key_pressed
    or al,al
    jz .escape
    cmp byte [menu_choice],0
    jne .quit
    call new_game
    jmp .done
.escape:
    push word ESCAPE
    call key_pressed
    or al,al
    jz .done
.quit:
    mov byte [game_state],EXITGAME
.done:
    pop ax
    ret
; Name: StatePlaying. Purpose: execute the required PLAYING frame order.
; Inputs: key and tick state. Output: game world updated. Preserves AX.
state_playing:
    push ax
    push word PKEY
    call key_pressed
    or al,al
    jz .escape
    mov byte [game_state],PAUSED
    jmp .done
.escape:
    push word ESCAPE
    call key_pressed
    or al,al
    jz .update
    mov byte [game_state],TITLE
    jmp .done
.update:
    push word 03Bh              ; F1: set 5 seconds for Section 7.7 test 11
    call key_pressed
    or al,al
    jz .coin_debug
    mov word [time_left],5
    mov word [clock_accum],0
.coin_debug:
    push word 03Ch              ; F2: set 99 coins for Section 7.7 test 13
    call key_pressed
    or al,al
    jz .update_game
    mov byte [coin_count],99
.update_game:
    call update_mario
    cmp byte [game_state],PLAYING
    jne .done
    call update_enemies
    call update_mushroom
    call update_coin_pop
    call resolve_entities
    cmp byte [game_state],PLAYING
    jne .camera
    call collect_coins
    call update_clock
    cmp byte [game_state],PLAYING
    jne .camera
    call check_flag
    cmp word [invuln],0
    je .camera
    dec word [invuln]
.camera:
    call update_camera
.done:
    pop ax
    ret
; Name: StatePaused. Purpose: accept resume or title while updates stay frozen.
; Inputs: key events. Output: state change only. Preserves AX.
state_paused:
    push ax
    push word PKEY
    call key_pressed
    or al,al
    jz .escape
    mov byte [game_state],PLAYING
    jmp .done
.escape:
    push word ESCAPE
    call key_pressed
    or al,al
    jz .done
    mov byte [game_state],TITLE
.done:
    pop ax
    ret
; Name: StateDying. Purpose: time the death animation and reduce lives.
; Inputs/outputs: state data only. Preserves all registers.
state_dying:
    inc word [state_timer]
    cmp word [state_timer],27
    jb .done
    dec byte [lives]
    mov word [state_timer],0
    cmp byte [lives],0
    je .gameover
    mov byte [game_state],LIFELOST
    ret
.gameover:
    mov byte [game_state],GAMEOVER
.done:
    ret
; Name: StateLifeLost. Purpose: show the delay then reset one life.
; Inputs/outputs: state data only. Preserves all registers.
state_lifelost:
    inc word [state_timer]
    cmp word [state_timer],36
    jb .done
    call reset_level
    mov byte [game_state],PLAYING
.done:
    ret
; Name: StateWinSequence. Purpose: slide, walk and award the time bonus.
; Inputs/outputs: state data only. Preserves AX,BX,DX.
state_winseq:
    push ax
    push bx
    push dx
    inc word [state_timer]
    cmp word [state_timer],18
    ja .walk
    mov ax,904
    push ax
    call set_mario_x
    mov ax,144
    sub ax,[win_feet]
    xor dx,dx
    mov bx,[state_timer]
    mul bx
    mov bx,18
    div bx
    add ax,[win_feet]
    push ax
    call set_mario_y
    jmp .check_end
.walk:
    mov ax,[state_timer]
    sub ax,18
    shl ax,1
    add ax,904
    push ax
    call set_mario_x
    mov ax,144
    push ax
    call set_mario_y
.check_end:
    cmp word [state_timer],36
    jb .done
    mov ax,[time_left]
    mov bx,50
    mul bx
    mov [time_bonus],ax
    push ax
    call add_score
    mov byte [game_state],COMPLETE
.done:
    pop dx
    pop bx
    pop ax
    ret
; Name: StateEnd. Purpose: return to title from complete/game-over screens.
; Inputs: Enter event. Output: state change. Preserves AX.
state_end:
    push ax
    push word ENTER
    call key_pressed
    or al,al
    jz .done
    mov byte [game_state],TITLE
.done:
    pop ax
    ret
; Name: StateExit. Purpose: terminal jump-table entry. Inputs/outputs: none.
state_exit:
    ret
draw_title:
    ; Name: DrawTitle. Purpose: draw title menu and current highlight.
    ; Inputs: menu_choice. Output: frame buffer. Preserves AX.
    push ax
    push word 8
    push word 152
    push word 256
    push word 24
    push word 32
    call fill_rect
    push word 14
    push word str_title
    push word 36
    push word 72
    call draw_text
    push word 15
    push word str_engine
    push word 52
    push word 112
    call draw_text
    push word 14
    push word str_start
    push word 96
    push word 104
    call draw_text
    push word 15
    push word str_exit
    push word 112
    push word 136
    call draw_text
    push word 15
    push word str_group
    push word 184
    push word 120
    call draw_text
    push word 15
    push word str_names
    push word 192
    push word 84
    call draw_text
    push word 14
    push word str_select
    mov ax,96
    cmp byte [menu_choice],0
    je .highlight
    mov ax,112
.highlight:
    push ax
    push word 80
    call draw_text
    pop ax
    ret
draw_pause:
    ; Name: DrawPause. Purpose: overlay PAUSED on the frozen scene.
    ; Inputs/outputs: frame buffer only. Preserves registers.
    push word 8
    push word 40
    push word 160
    push word 80
    push word 80
    call fill_rect
    push word 14
    push word str_paused
    push word 96
    push word 136
    call draw_text
    ret
state_table dw state_title,state_playing,state_paused,state_dying,state_lifelost,state_winseq,state_end,state_end,state_exit
game_state db TITLE
menu_choice db 0
state_timer dw 0
str_title db 'SUPER MARIO',0
str_engine db 'ENGINE',0
str_start db 'START GAME',0
str_exit db 'EXIT',0
str_group db 'GROUP --',0
str_names db 'AFHAM  AHMAD  HIJAB',0
str_select db '>',0
str_paused db 'PAUSED',0
; =============================================================================

; =============================================================================
; OWNER: S3  |  SLOT: S3-C4
; Enemies and shells: update_enemies, enemy_contact_turn, shell_kills (Module 11)
; -----------------------------------------------------------------------------
; Enemies, shells, mushroom, and entity collisions (Modules 10, 11, 12)
; -----------------------------------------------------------------------------

; Module 11 enemies and Module 12 mushroom are below.
; Module 11. Six fixed-size enemy records; no more than six can be active.
update_enemies:
    ; Inputs: enemy table/camera/map. Output: enemy records updated.
    ; Preserves AX,BX,CX,DX,SI,DI.
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov si,enemies
    xor di,di
    mov cx,6
.loop:
    push cx
    cmp byte [si+7],3
    jne .not_removed
    jmp .next
.not_removed:
    cmp byte [si+7],2
    jne .not_flat
    inc byte [si+9]
    cmp byte [si+9],18
    jae .flat_expired
    jmp .next
.flat_expired:
    mov byte [si+7],3
    jmp .next
.not_flat:
    mov ax,[camera_x]
    add ax,336
    cmp [si],ax
    jbe .near_screen
    jmp .next
.near_screen:
    mov ax,[camera_x]
    cmp ax,32
    jb .active
    sub ax,32
    cmp [si],ax
    jae .active
    mov byte [si+7],3
    jmp .next
.active:
    mov byte [si+10],1
    cmp byte [si+7],4
    jne .stationary
    cmp byte [si+9],0
    je .stationary
    dec byte [si+9]
.stationary:
    cmp byte [si+7],1
    jne .not_stationary
    jmp .next
.not_stationary:
    cmp byte [si+7],4
    jne .walking
    mov ax,1266
    jmp .speed
.walking:
    mov ax,[si+4]
.speed:
    cmp byte [si+8],1
    je .positive
    neg ax
.positive:
    add [enemy_frac+di],ax
    mov ax,[enemy_frac+di]
    mov cl,8
    sar ax,cl
    and word [enemy_frac+di],00FFh
    add [si],ax
    mov ax,[si]
    cmp byte [si+8],1
    jne .left_front
    add ax,16
    jmp .wall
.left_front:
    dec ax
.wall:
    mov [sample_x],ax
    mov bx,[si+2]
    add bx,8
    push si
    push bx
    push ax
    call get_tile
    pop si
    xor ah,ah
    push ax
    call tile_solid
    or al,al
    jnz .reverse
    mov ax,[sample_x]
    mov bx,[si+2]
    add bx,17
    push si
    push bx
    push ax
    call get_tile
    pop si
    xor ah,ah
    push ax
    call tile_solid
    or al,al
    jnz .contact
    cmp byte [si+7],4
    je .fall
    cmp byte [si+6],1
    je .reverse
.fall:
    add word [si+2],2
    cmp word [si+2],192
    jb .next
    mov byte [si+7],3
    jmp .next
.contact:
    push si
    call enemy_contact_turn
    jmp .next
.reverse:
    cmp byte [si+8],1
    jne .face_right
    mov byte [si+8],255
    jmp .next
.face_right:
    mov byte [si+8],1
.next:
    add si,12
    add di,2
    pop cx
    dec cx
    jz .all_done
    jmp .loop
.all_done:
    call shell_kills
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

enemy_contact_turn:
    ; Input: current enemy-record pointer on stack. Output: its direction may turn.
    ; Preserves AX,BX,CX,DI,SI,BP.
    push bp
    mov bp,sp
    push ax
    push bx
    push cx
    push di
    push si
    mov si,[bp+4]
    mov di,enemies
    mov cx,6
.loop:
    cmp di,si
    je .next
    cmp byte [di+7],0
    jne .next
    mov ax,[si+2]
    sub ax,[di+2]
    cmp ax,-15
    jl .next
    cmp ax,15
    jg .next
    mov ax,[si]
    sub ax,[di]
    cmp ax,-15
    jl .next
    cmp ax,15
    jg .next
    cmp byte [si+8],1
    jne .moving_left
    cmp ax,0
    jge .next
    mov byte [si+8],255
    jmp .done
.moving_left:
    cmp ax,0
    jle .next
    mov byte [si+8],1
    jmp .done
.next:
    add di,12
    loop .loop
.done:
    pop si
    pop di
    pop cx
    pop bx
    pop ax
    pop bp
    ret 2

shell_kills:
    ; Inputs: enemy table. Output: shell victims removed and scored.
    ; Preserves AX,CX,DX,SI,DI.
    push ax
    push cx
    push dx
    push si
    push di
    mov si,enemies
    mov cx,6
.outer:
    push cx
    cmp byte [si+7],4
    jne .outer_next
    mov di,enemies
    mov cx,6
.inner:
    cmp si,di
    je .inner_next
    cmp byte [di+7],3
    je .inner_next
    cmp byte [di+7],2
    je .inner_next
    mov ax,[si]
    sub ax,[di]
    cmp ax,-15
    jl .inner_next
    cmp ax,15
    jg .inner_next
    mov ax,[si+2]
    sub ax,[di+2]
    cmp ax,-15
    jl .inner_next
    cmp ax,15
    jg .inner_next
    mov byte [di+7],3
    push word 500
    call add_score
.inner_next:
    add di,12
    loop .inner
.outer_next:
    add si,12
    pop cx
    loop .outer
    pop di
    pop si
    pop dx
    pop cx
    pop ax
    ret

enemy_frac times 6 dw 0
sprite_goomba:
    db '................'
    db '.....DDDDDD.....'
    db '...DDDDDDDDDD...'
    db '..DDDDDDDDDDDD..'
    db '.DDDDDDDDDDDDDD.'
    db '.DDDDDDDDDDDDDD.'
    db '.DDWWDDDDWWDDDD.'
    db '.DDWKDDDDWKDDDD.'
    db '..DDDDDDDDDDDD..'
    db '...DDDDDDDDDD...'
    db '...SSDDDDDDSS...'
    db '..SSSDDDDSSSS...'
    db '.SSSS....SSSS...'
    db '.DDDD....DDDD...'
    db 'DDDDD....DDDDD..'
    db '................'
sprite_flat:
    db '................'
    db '................'
    db '................'
    db '................'
    db '................'
    db '................'
    db '................'
    db '..DDDDDDDDDDDD..'
    db '.DDWWDDDDWWDDDD.'
    db '.DDWKDDDDWKDDDD.'
    db '.DDDDDDDDDDDDDD.'
    db '..DDDDDDDDDDDD..'
    db '...SSSSSSSSSS...'
    db '..SSSSSSSSSSSS..'
    db '................'
    db '................'
sprite_koopa:
    db '.....GGGG.......'
    db '....GGGGGG......'
    db '...GGGGGGGG.....'
    db '...GGWWGGGG.....'
    db '...GGWKGGS......'
    db '...GGGGGGSS.....'
    db '....SSSSSS......'
    db '..GGGGGGGGGG....'
    db '.GGGGGGGGGGGG...'
    db '.GGGWWGGGWWGG...'
    db '.GGGGGGGGGGGG...'
    db '..GGGGGGGGGG....'
    db '...SSGGGGSS.....'
    db '...SS....SS.....'
    db '..SSS....SSS....'
    db '................'
sprite_shell:
    db '................'
    db '................'
    db '....GGGGGGGG....'
    db '...GGGGGGGGGG...'
    db '..GGWGGGGWGGGG..'
    db '.GGGGGGGGGGGGGG.'
    db '.GGGGWGGWGGGGGG.'
    db '.GGGGGGGGGGGGGG.'
    db '.GGWGGGGGGWGGGG.'
    db '..GGGGGGGGGGGG..'
    db '..WWWWWWWWWWWW..'
    db '...SSSSSSSSSS...'
    db '................'
    db '................'
    db '................'
    db '................'
; enemy record: x word, y word, vx word, type byte, state byte,
; direction byte, timer byte, activation byte, padding byte
enemy_initial:
    dw 220,144,211
    db 0,0,255,0,0,0
    dw 340,144,211
    db 0,0,255,0,0,0
    dw 470,144,316
    db 1,0,255,0,0,0
    dw 600,144,211
    db 0,0,255,0,0,0
    dw 715,144,316
    db 1,0,255,0,0,0
    dw 790,144,211
    db 0,0,255,0,0,0
enemies times 6*12 db 0
; =============================================================================

; =============================================================================
; OWNER: S3  |  SLOT: S3-C5
; Stomps, shell kicks, mushroom power-up and their sprites (Modules 11, 12)
update_mushroom:
    ; Inputs: mushroom/map/camera state. Output: mushroom movement/removal.
    ; Preserves AX,BX,SI.
    push ax
    push bx
    push si
    cmp byte [mush_active],0
    jne .active
    jmp .done
.active:
    mov ax,422
    cmp byte [mush_dir],1
    je .move
    neg ax
.move:
    add [mush_frac],ax
    mov ax,[mush_frac]
    mov cl,8
    sar ax,cl
    and word [mush_frac],00FFh
    add [mush_x],ax
    mov ax,[mush_x]
    cmp byte [mush_dir],1
    jne .left
    add ax,16
    jmp .wall
.left:
    dec ax
.wall:
    mov bx,[mush_y]
    add bx,8
    push bx
    push ax
    call get_tile
    xor ah,ah
    push ax
    call tile_solid
    or al,al
    jz .ground
    xor byte [mush_dir],1
.ground:
    mov ax,[mush_x]
    add ax,8
    mov bx,[mush_y]
    add bx,17
    push bx
    push ax
    call get_tile
    xor ah,ah
    push ax
    call tile_solid
    or al,al
    jnz .remove_check
    add word [mush_y],2
.remove_check:
    cmp word [mush_y],192
    jge .remove
    mov ax,[camera_x]
    sub ax,16
    cmp [mush_x],ax
    jge .done
.remove:
    mov byte [mush_active],0
.done:
    pop si
    pop bx
    pop ax
    ret

kick_shell:
    ; Input: shell record pointer on stack. Output: moving shell and +400.
    ; Preserves AX,SI,BP.
    push bp
    mov bp,sp
    push ax
    push si
    mov si,[bp+4]
    mov byte [si+7],4
    mov byte [si+9],8
    call get_mario_x
    cmp ax,[si]
    jg .left
    mov byte [si+8],1
    jmp .points
.left:
    mov byte [si+8],255
.points:
    push word 400
    call add_score
    pop si
    pop ax
    pop bp
    ret 2
stomp_enemy:
    ; Input: enemy record pointer on stack. Output: stomp state, bounce and award.
    ; Preserves AX,BX,SI,BP.
    push bp
    mov bp,sp
    push ax
    push bx
    push si
    mov si,[bp+4]
    cmp byte [stomp_chain],10
    jae .one_up
    xor bx,bx
    mov bl,[stomp_chain]
    shl bx,1
    mov ax,[stomp_points+bx]
    push ax
    call add_score
    inc byte [stomp_chain]
    jmp .state
.one_up:
    call add_life
    inc byte [stomp_chain]
.state:
    mov word [vy],0FB0Eh
    cmp byte [key_state+SPACE],0
    je .enemy_state
    mov word [vy],0F950h
.enemy_state:
    cmp byte [si+6],1
    jne .goomba
    mov byte [si+7],1
    mov byte [si+9],0
    jmp .done
.goomba:
    mov byte [si+7],2
    mov byte [si+9],0
.done:
    pop si
    pop bx
    pop ax
    pop bp
    ret 2

stomp_points dw 100,200,400,500,800,1000,2000,4000,5000,8000

draw_enemies:
    ; Name: DrawEnemies. Purpose: draw visible active enemy records.
    ; Inputs: enemy table/camera. Output: frame buffer. Preserves AX,BX,CX,SI.
    push ax
    push bx
    push cx
    push si
    mov si,enemies
    mov cx,6
.loop:
    cmp byte [si+7],3
    je .next
    mov ax,[si]
    sub ax,[camera_x]
    cmp ax,-16
    jle .next
    cmp ax,320
    jge .next
    mov bx,sprite_goomba
    cmp byte [si+6],1
    jne .type_done
    mov bx,sprite_koopa
    cmp byte [si+7],1
    jne .type_done
    mov bx,sprite_shell
.type_done:
    cmp byte [si+7],2
    jne .draw
    mov bx,sprite_flat
.draw:
    push cx
    push si
    push word 0
    push bx
    push word [si+2]
    push ax
    call draw_sprite
    pop si
    pop cx
.next:
    add si,12
    loop .loop
    pop si
    pop cx
    pop bx
    pop ax
    ret
draw_mushroom:
    ; Name: DrawMushroom. Purpose: draw the active visible mushroom.
    ; Inputs: mushroom/camera state. Output: frame buffer. Preserves AX.
    push ax
    cmp byte [mush_active],0
    je .done
    mov ax,[mush_x]
    sub ax,[camera_x]
    push word 0
    push word sprite_mush
    push word [mush_y]
    push ax
    call draw_sprite
.done:
    pop ax
    ret

stomp_chain db 0
invuln dw 0
mush_active db 0
mush_frac dw 0
mush_dir db 1
mush_x dw 0
mush_y dw 0
sprite_mush:
    db '................'
    db '.....RRRRRR.....'
    db '...RRRRRRRRRR...'
    db '..RRWWRRRRWWRR..'
    db '.RRRWWRRRRWWRRR.'
    db '.RRRRRRRRRRRRRR.'
    db '..RRRRRRRRRRRR..'
    db '...RRRRRRRRRR...'
    db '....SSSSSSSS....'
    db '....SSSSSSSS....'
    db '....SSWSSWSS....'
    db '....SSKSSKSS....'
    db '....SSSSSSSS....'
    db '.....SSSSSS.....'
    db '................'
    db '................'
sprite_coin:
    db '................'
    db '......YYYY......'
    db '....YYYYYYYY....'
    db '...YYWWWWYYYY...'
    db '..YYWWYYWWYYYY..'
    db '..YYWWYYWWYYYY..'
    db '..YYWWYYWWYYYY..'
    db '..YYWWYYWWYYYY..'
    db '..YYWWYYWWYYYY..'
    db '..YYWWYYWWYYYY..'
    db '..YYWWWWWWYYYY..'
    db '...YYYYYYYYYY...'
    db '....YYYYYYYY....'
    db '......YYYY......'
    db '................'
    db '................'
; =============================================================================

; =============================================================================
; OWNER: S3  |  SLOT: S3-C6
; Clock, death, win sequence and end screens (Modules 8, 14, 15)
update_clock:
    ; Inputs: tick_delta. Output: real-second clock/death state. Preserves AX,BX,DX.
    push ax
    push bx
    push dx
    mov ax,[tick_delta]
    mov bx,10
    mul bx
    add [clock_accum],ax
.loop:
    cmp word [clock_accum],182
    jb .done
    sub word [clock_accum],182
    cmp word [time_left],0
    je .done
    dec word [time_left]
    jnz .loop
    mov byte [pit_death],0
    call begin_death
.done:
    pop dx
    pop bx
    pop ax
    ret

begin_death:
    ; Inputs: current state. Output: DYING state and zeroed state timer.
    cmp byte [game_state],PLAYING
    jne .done
    mov byte [game_state],DYING
    mov word [state_timer],0
.done:
    ret

check_flag:
    ; Inputs: Mario/map state. Output: flag award and WINSEQ when overlapping.
    ; Preserves AX,BX,DX,SI.
    push ax
    push bx
    push dx
    push si
    call get_mario_x
    add ax,8
    call get_mario_y
    sub ax,4
    mov bx,ax
    call get_mario_x
    add ax,8
    push bx
    push ax
    call get_tile
    cmp al,FLAG
    jne .done
    mov ax,bx
    shr ax,1
    shr ax,1
    shr ax,1
    shr ax,1
    cmp ax,3
    ja .zone4
    mov ax,5000
    jmp .award
.zone4:
    cmp ax,4
    jne .zone5
    mov ax,2000
    jmp .award
.zone5:
    cmp ax,5
    jne .zone67
    mov ax,800
    jmp .award
.zone67:
    cmp ax,8
    jae .bottom
    mov ax,400
    jmp .award
.bottom:
    mov ax,100
.award:
    push ax
    call add_score
    mov byte [game_state],WINSEQ
    mov word [state_timer],0
    call get_mario_y
    mov [win_feet],ax
.done:
    pop si
    pop dx
    pop bx
    pop ax
    ret

draw_life_lost:
    ; Name: DrawLifeLost. Purpose: draw world and remaining lives.
    ; Inputs: lives. Output: frame buffer. Preserves AX.
    push ax
    push word 8
    push word 200
    push word 320
    push word 0
    push word 0
    call fill_rect
    push word 15
    push word str_worldlost
    push word 64
    push word 96
    call draw_text
    mov al,[lives]
    xor ah,ah
    push ax
    call two_digit_text
    push word 14
    push word small_num
    push word 104
    push word 152
    call draw_text
    pop ax
    ret
draw_complete:
    ; Name: DrawComplete. Purpose: draw final score, coins and time bonus.
    ; Inputs: completion totals. Output: frame buffer. Preserves AX.
    push ax
    call draw_end_box
    push word 14
    push word str_complete
    push word 32
    push word 80
    call draw_text
    push word 15
    push word str_score
    push word 64
    push word 48
    call draw_text
    call score_to_text
    push word 15
    push word num_text
    push word 64
    push word 160
    call draw_text
    push word 15
    push word str_coins
    push word 80
    push word 48
    call draw_text
    mov al,[coin_count]
    xor ah,ah
    push ax
    call two_digit_text
    push word 15
    push word small_num
    push word 80
    push word 160
    call draw_text
    push word 15
    push word str_timeleft
    push word 96
    push word 48
    call draw_text
    mov ax,[time_left]
    push ax
    call three_digit_text
    push word 15
    push word time_num
    push word 96
    push word 160
    call draw_text
    push word 15
    push word str_timebonus
    push word 112
    push word 48
    call draw_text
    mov ax,[time_bonus]
    push ax
    call five_digit_text
    push word 14
    push word bonus_num
    push word 112
    push word 160
    call draw_text
    push word 15
    push word str_continue
    push word 152
    push word 48
    call draw_text
    pop ax
    ret
draw_game_over:
    ; Name: DrawGameOver. Purpose: draw final score and continue prompt.
    ; Inputs: score. Output: frame buffer. Preserves registers.
    call draw_end_box
    push word 14
    push word str_gameover
    push word 56
    push word 104
    call draw_text
    push word 15
    push word str_score
    push word 88
    push word 80
    call draw_text
    call score_to_text
    push word 15
    push word num_text
    push word 88
    push word 144
    call draw_text
    push word 15
    push word str_continue
    push word 144
    push word 48
    call draw_text
    ret
draw_end_box:
    ; Name: DrawEndBox. Purpose: draw the common end-screen panel.
    ; Inputs/outputs: frame buffer only. Preserves registers.
    push word 8
    push word 180
    push word 288
    push word 16
    push word 16
    call fill_rect
    ret


time_left dw 300
time_bonus dw 0
clock_accum dw 0
win_feet dw 144
pit_death db 0
str_worldlost db 'WORLD 1-1  LIVES LEFT',0
str_complete db 'LEVEL COMPLETE',0
str_gameover db 'GAME OVER',0
str_continue db 'PRESS ENTER TO CONTINUE',0
str_timeleft db 'TIME LEFT',0
str_timebonus db 'TIME BONUS',0
; =============================================================================

; -----------------------------------------------------------------------------
; State, input, world, actor, and renderer data (Module 1)
; -----------------------------------------------------------------------------

stack_space times 2048 db 0
stack_top:
program_end:
