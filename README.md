# Floppy Slots (CC:Tweaked)

A touch slot machine for the Mavric bank server. It uses a floppy disk ID as the account ID and the five-digit account PIN. It does not accept or pay physical coins.

The slot layout and the six NFP symbols (`7`, bell, diamond, dollar, none, and orange) are adapted from [GregoryTheThird/CC-Tweaked-Casino](https://github.com/GregoryTheThird/CC-Tweaked-Casino). The sprites are in `images/`; their MIT attribution and license are in [ASSET-LICENSE.txt](ASSET-LICENSE.txt).

## Install

1. Keep `slot_machine_wired.lua` and the `images` folder together on the casino computer. The program loads the NFP files from that folder. `slot_machine.lua` is an identical alternate filename.
2. Connect the Advanced Computer's wireless modem on the left to the bank server's Rednet network. The disk drive can be exposed through the wired modem network.
3. The bank server ID is set to `6829` near the top of the Lua file.
4. Start the program with `slot_machine_wired` (or `slot_machine`). BlackjackMP installed by `gitGet install MavricMC/CC-BlackjackMP` is a separate program; this slot machine uses its `banking` protocol message format with your bank server ID `6829`.
5. Insert a floppy disk registered as a bank account. Enter its five-digit PIN and press `OK`. Once accepted, the PIN pad disappears and the balance is shown.

## Controls

The base bet is $5. Choose a bet with the multiplier buttons: x1 = $5, x3 = $15, x5 = $25, x10 = $50, or x25 = $125. Press `SPIN` (large monitor) or `GO` (compact monitor) to play. The chosen bet is withdrawn before the reels spin; a prize is credited to the same bank account.

On a large monitor, the PIN page has a touch numpad with visible `0`, `CLR`, and `OK` buttons. After PIN confirmation, the numpad is hidden and the bet buttons appear.

On a single monitor block, the compact interface uses four rows: the PIN keypad shows `1–9` plus `C`, `0`, and `OK`; the play screen shows the balance, reel symbols, five bet choices, and `GO`. The small block cannot render the NFP pictures at their full detail, so it displays short symbol labels there. A larger monitor layout (at least 35 columns by 25 rows at the chosen text scale) shows the original NFP sprites scrolling downward and stopping one reel at a time.

## Prize multipliers

- Three diamonds: bet x10
- Three dollar symbols: bet x8
- Three sevens: bet x6
- Three bells: bet x4
- Three oranges: bet x2
- A `none` symbol or a mixed result: no payout
