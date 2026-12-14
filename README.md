# Floppy Slots (CC:Tweaked)

A touch slot machine for the Mavric bank server. It uses a floppy disk ID as the account ID and the five-digit account PIN. It does not accept or pay physical coins.

The slot layout and the six NFP symbols (`7`, bell, diamond, dollar, none, and orange) are adapted from [GregoryTheThird/CC-Tweaked-Casino](https://github.com/GregoryTheThird/CC-Tweaked-Casino). The sprites are in `images/`; their MIT attribution and license are in [ASSET-LICENSE.txt](ASSET-LICENSE.txt). The included sprites have been redrawn with additional color and shading.

## Install

1. Keep `slot_machine_wired.lua` and the `images` folder together on the casino computer. The program loads the NFP files from that folder. `slot_machine.lua` is an identical alternate filename.
2. Join four monitors into a 2×2 wall and connect the joined monitor to the computer. At text scale `0.5`, the large UI uses at least 35 columns by 19 rows.
3. Connect the Advanced Computer's wireless modem on the left to the bank server's Rednet network. The disk drive can be exposed through the wired modem network. Connect the speaker directly to the computer's right side.
4. The bank server ID is set to `6829` near the top of the Lua file.
5. Start the program with `slot_machine_wired` (or `slot_machine`). BlackjackMP installed by `gitGet install MavricMC/CC-BlackjackMP` is a separate program; this slot machine uses its `banking` protocol message format with your bank server ID `6829`.
6. Insert a floppy disk registered as a bank account. Enter its five-digit PIN and press `OK`. Once accepted, the PIN pad disappears and the balance is shown.

## Exit lock

`Ctrl+T` or `Ctrl+R` opens the exit-password prompt. The program exits only after the password is entered on the computer keyboard. The password is configured as `EXIT_PASSWORD` near the top of the Lua file. No redstone input or output is used for this lock.

## Controls

The maximum bet is $2,000. Each floppy is limited to 50 spin attempts before a 15-minute real-time break. The 50th attempt starts the break; once the timer ends, another 50 attempts are available. The limit is reserved on the floppy before the bank withdrawal, so a declined or unanswered withdrawal also counts as an attempt. The monitor shows the countdown when the card is inserted, including on the PIN screen. Auto-spin stops when the break begins. The file `.slot_spin_limit` is stored on the floppy, allowing the limit to survive a restart and follow the card to another machine running this version. The floppy must be writable and have room for this file.

The base bet is $5. All bets stay in $5 steps. The bet buttons subtract $5, clear the bet back to $5, or add $15, $30, $50, or $100. Tap the plus buttons repeatedly to keep increasing the bet; it cannot go below $5 or above the available account balance. Press `SPIN` (2×2 monitor wall) or `GO` (compact monitor) to play. The chosen bet is withdrawn before the reels spin; a prize is credited to the same bank account. The `AUTO` button starts repeated spins using the current bet; tap it again to stop. It blinks green while enabled and stops if the card is removed or the balance cannot cover the next bet. The speaker plays a high ping when a spin starts, then a drum hit and a low descending didgeridoo groan on a loss. Each winning symbol has its own sound: harp for oranges, a three-note bell melody for bells, pling for sevens, chime for dollar signs, and a higher bell “bing bing bing” jackpot repeated three times for diamonds. All notes use the configured maximum volume. No redstone is used.

On a large monitor, the PIN page has a touch numpad with visible `0`, `CLR`, and `OK` buttons. After PIN confirmation, the numpad is hidden and the bet buttons appear.

On a single monitor block, the compact interface uses four rows: the PIN keypad shows `1–9` plus `C`, `0`, and `OK`; the play screen shows the balance, reel symbols, six bet controls, and `GO`. The small block cannot render the NFP pictures at their full detail, so it displays short symbol labels there. A 2×2 monitor wall (at least 35 columns by 19 rows at the chosen text scale) shows the original NFP sprites in three large reels over an animated dark casino background. During a spin, each picture scrolls downward and the reels stop one at a time; the background lights keep moving while the machine is idle or running.

## Prize multipliers

- Three diamonds: bet x10
- Three dollar symbols: bet x8
- Three sevens: bet x6
- Three bells: bet x4
- Three oranges: bet x2
- A `none` symbol or a mixed result: no payout

The machine now has a 22.1% chance per spin to land a paying three-of-a-kind (about 1 in 4.5 spins), a 35% relative reduction from 34%. Winning symbols are selected in the requested relative ratio: orange 40, bell 38, seven 20, dollar 14, and diamond 8. `None` has a 16.7% selection chance for each independently chosen reel symbol. The payout multipliers are unchanged.
