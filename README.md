# Super Mario Engine

EL2003 Computer Organization and Assembly Language semester project, Section 3E, instructor Shahzad Tanveer. Repository: <https://github.com/Afhamyub/Super-Mario-Assembly---NASM->.

## Team and modules

| Member | Roll number | Modules built |
| --- | --- | --- |
| Afham Ayub (team leader) | 25F-0651 | Modules 1, 2, 3, 4, 5, 7, 8 and the drawing half of 6 — program skeleton, interrupt handlers, VGA drawing, frame buffer, level map/tile drawing, camera |
| Ahmad Hassan | 25F-0575 | Modules 9, 10 and the gameplay half of 6 and 12 — player physics, collision detection, block/coin triggers, mushroom pickup |
| Hijab Habib | 25F-0518 | Modules 11, 13, 14, 15 and the power-up half of 12 — enemies and shells, score/health/lives/HUD, game states and screens, win/lose/restart/exit |

## Build and run

Run `build.bat` from Windows to assemble `MARIO.COM` with `C:\nasm\nasm-win64.exe`, then run `run.bat` to start the game in DOSBox. The existing `C:\nasm\nasm.exe` is a DOS build and cannot assemble reliably in the current DOSBox environment. The launcher selects 20,000 DOSBox CPU cycles.

The equivalent Windows build command is:

```text
C:\nasm\nasm-win64.exe -f bin -o MARIO.COM mario.asm
```

The program uses VGA Mode 13h. The `.COM` code, data, and stack share one segment. It resizes its DOS memory block with `INT 21h/AH=4Ah`, then allocates a separate 4,000-paragraph (64,000-byte) frame buffer with `INT 21h/AH=48h`. It clears the buffer with `REP STOSW` and copies each completed frame to video memory with `REP MOVSW`. It frees the buffer and restores text mode and the interrupt vectors on exit.

## Controls

| Key | Action |
| --- | --- |
| Left and Right arrows | Move |
| Left Shift | Run |
| Space | Jump; hold for a higher jump |
| Up and Down arrows | Select title option |
| Enter | Start, select, or continue after an end screen |
| P | Pause or resume |
| Esc | Return to title; exit from title |

The following Section 7.7 demonstration keys are enabled only while playing:

| Key | Demonstration action |
| --- | --- |
| F1 | Set time to five seconds to test clock expiry |
| F2 | Set coins to 99 so the next coin tests the extra life |

## Game states

`TITLE` selects START or EXIT. `PLAYING` updates physics, enemies, collisions, score, time, camera, and the image once per timer tick. `PAUSED` keeps the current scene and freezes updates and time. `DYING` displays the death motion before reducing lives. `LIFE LOST` shows the remaining lives, then restores the level. `WIN SEQUENCE` slides Mario down the pole and moves him toward the exit. `LEVEL COMPLETE` adds the remaining-time bonus and shows the final score. `GAME OVER` shows the final score after the last life. `EXIT` restores the keyboard and timer vectors and returns to DOS.

## Verification and limitations

The corrected source assembles without errors. The previous executable was observed entering title, gameplay, life lost, and game over states. A full interactive play-through of this corrected build has not been completed. The frames in `docs/screenshots` are captures from an earlier build.

The frame loop follows the manual directly: it waits for the word-sized timer counter to change, computes the elapsed ticks and performs one update/draw pass. The INT 1Ch handler preserves its registers, increments that counter, chains to the saved handler with `PUSHF` and a far call, then returns with `IRET`.

The enemy update loop now preserves its enemy-record pointer while looking up map tiles. Without that preservation, the loop could write through a map index and corrupt game state.

## Manual implementation and bonus features

- `FillRect` computes the initial row offset with shifts (`y*256 + y*64`) as described in Module 2.
- The decimal conversion routines divide by 10, push remainders, then pop them into the output strings as described in Module 13.
- No optional bonus feature is implemented. The visible coin released by a block is part of the required block behavior, and F1/F2 are allowed demonstration keys from Section 7.7.

The report still contains a placeholder for the actual group number. Most of the Section 7.6 screenshot checklist (scrolling, hero forms, brick break, stomp chain, hurt/blink, deaths, flag zones, pause/game-over, and the GitHub commit-history page for each member) still needs to be captured during the formal demonstration.

## Reference material

- NASM manual: <https://www.nasm.us/doc/nasm10.html>
- Ralf Brown's Interrupt List: <https://www.ctyme.com/rbrown.htm>
- Intel 8086 Family User's Manual: <https://bitsavers.org/components/intel/8086/9800722-03_The_8086_Family_Users_Manual_Oct79.pdf>
- DOSBox 0.74-3 manual: <https://www.dosbox.com/DOSBoxManual.html>
