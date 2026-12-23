# Casino / Floppy Slots

An English touch slot machine for CC:Tweaked. The reel graphics, animated background, keypad, sound and leaderboard reporting are built into one Lua file.

[Watch the monitor simulation](Floppy-Slots.gif) with example balances and a staged jackpot.

## Install

1. Copy `floppy_v2.lua` to each Advanced Computer. Keep the existing data on each machine. The two previous filenames, `slot_machine_wired.lua` and `slot_machine.lua`, contain the same program. Install just one of the three. The former `images/` files and their license are retained for older versions.
2. Connect a 2×2 wall of Advanced Monitors. The program sets scale 0.5. The full view requires 33 columns and 16 rows. A smaller monitor uses text symbols and compact controls.
3. Use the wireless modem on the left, the wired modem and disk drive on the bottom network, and an optional speaker on the right. If multiple cabinets share a cable, set `MONITOR` and `DRIVE` to each cabinet's peripheral names, for example `"monitor_2"` and `"drive_0"`. With automatic discovery it uses the first device of each type.
4. The default bank is computer 6829 on the `banking` protocol. Set `ATM_NAME` per cabinet for the bank log, for example `"Slot_1"`. Use a separate computer for each cabinet. Set up one shared jackpot as described below.
5. The existing leaderboard receives confirmed results under `Slot Machine` through `casino_leaderboard_v1`. Set `LEADERBOARD_ID` to send directly or leave it unset to broadcast. Allow the game computer on the leaderboard if it uses an allowlist. The game retries queued results until acknowledged. The leaderboard event contains the card ID, optional label, bet, payout, balance, time and a unique ID. The PIN goes only into the bank request.

## Start automatically

Put `startup.lua` and `floppy_v2.lua` in the root directory of each slot computer. If your existing startup script runs other programs, keep them and replace only the line that starts the old slot game. Start the new game once with `shell.run("/floppy_v2.lua")`. The same startup line works on every cabinet. The first launch displays the computer ID and prompts for the jackpot setup below. A configured cabinet starts directly with its saved role.

## Link the cabinets

Finish any pending bank rounds before upgrading. Keep each computer's own `/.floppy_slots_v2` and backup in place. Copy only the program between computers. Each cabinet contributes its previous local jackpot once when it joins. For example, three old pots of $100, $200 and $300 start at $600 together.

Run `id` on each computer to find its ID. Pick one cabinet that stays running in a loaded chunk within wireless range of all the others. It also works as a normal slot machine. For example, if the slot computers are 101, 102 and 103, start them in this order, substituting your actual computer IDs.

| Computer | First command in CraftOS |
| --- | --- |
| 101 (host) | `floppy_v2 host 102 103` |
| 102 | `floppy_v2 join 101` |
| 103 | `floppy_v2 join 101` |

If the program starts automatically and shows **Jackpot setup**, enter just `host 102 103` or `join 101` there. Keep 6829 for banking. After setup the computers remember their roles. Start each with `floppy_v2` as usual. To add cabinet 104 later, restart the same host with `floppy_v2 host 104`, then run `floppy_v2 join 101` on 104. Existing members stay registered.

The host sends changes immediately. Each cabinet also refreshes every two seconds. If the host stops responding for six seconds, the game pauses AUTO and blocks new wagers until the link returns. If a screen stays on **Linking...**, check the host's power, loaded chunk, wireless range and the list of allowed IDs. Use a trusted Rednet network. The jackpot messages use computer IDs for routing and filtering and carry no PIN or card ID.

## Add a one-time jackpot bonus

On the host only, exit the game while idle and run `edit floppy_v2.lua`. Near the top, set the amount to add and a new bonus ID. For example, the following settings add $5,000 to the current jackpot on the next launch.

```lua
local JACKPOT_BONUS = 5000
local JACKPOT_BONUS_ID = 1
```

Save and run `floppy_v2` on the host. The host saves the highest applied ID in its existing ledger and updates the connected displays. Reboots and jackpot payouts do not repeat the bonus. For another bonus, set the amount and increase the ID to 2, then 3, and so on. Setting the amount to 0 disables additions and leaves the current jackpot intact. No bank account is debited when adding a bonus. The normal black diamond payout rules still apply. Leave `startup.lua` and the other cabinets as they are.

## Play

Insert a bank floppy, enter its five-digit PIN and press **OK**. **CLR** clears the PIN. With a card signed in, **CLR** resets the bet to $5. Bets use $5 steps up to $2,000 or the available balance, whichever is lower. **SPIN** starts one round. **AUTO** repeats the current bet and flashes green. Tap again during a round to stop future bets. Removing the card also stops AUTO. A paid spin always settles to its original card.

The same floppy has 250 spins across updated cabinets, followed by a 15-minute real-time break. The PIN screen shows the remaining spins or countdown. The computer saves the counter in `.slot_spin_limit` on the writable floppy. Upgrade all cabinets together. A running break from the previous 50-spin version is respected. A spin is reserved before withdrawal. A declined bet restores it when the same floppy is still mounted. An interrupted or uncertain transaction can consume a spin.

## Reels and jackpot

Each reel draws independently. The black diamond probabilities are 4/325, 1/64 and 13/25. Three black diamonds win the shared jackpot with a **0.01% chance per spin**. That averages one jackpot per 10,000 spins across all linked cabinets. Each spin has the same chance, regardless of earlier results. The gold-rimmed black diamond is labelled **BLACK GEM**. Each ordinary three-symbol win keeps its previous probability and payout.

Update the game file on every cabinet. Each computer rolls its own reels, including those connected to a shared jackpot host.

| Three matching symbols | Credit |
| --- | ---: |
| Cherry | 2× bet |
| Lemon | 3× bet |
| Bell | 5× bet |
| Diamond | 20× bet |
| Seven | 50× bet |
| Black diamond | Full jackpot |

Every confirmed withdrawal adds the entire bet to the shared jackpot, including bets on winning spins. The bank pays ordinary prizes separately. Mixed reels pay zero. Only three black diamonds reserve the available jackpot, including the winning bet. The host subtracts that exact amount after the bank confirms payment. A later bet stays in the next jackpot. If two cabinets hit at once, the host processes them in arrival order so the second prize includes only money still available.

For example, with $500 in the jackpot a $10 cherry win pays $20 and leaves $510. A $10 black diamond triple then wins $520. If another cabinet contributes $5 before payment completes, all cabinets show $5 after the bank confirms payment. Otherwise the counter returns to $0.

This rule returns all wagers through jackpots over time, plus ordinary prizes. The theoretical long-run payout with a fixed bet is about 110.94% of stakes.

## Storage and recovery

Keep `/.floppy_slots_v2` and its backup on each original computer. The host stores the shared total, member records and reserved prizes. Each machine stores its link, unresolved round and queued leaderboard events. Run one copy per computer. During a network outage, a confirmed wager or jackpot payout waits for the host. The game retries the same numbered update until acknowledged. An unanswered withdrawal or deposit pauses play because the bank protocol has no transaction ID. No uncertain bank transfer is repeated automatically.

Use Ctrl+T or a short Ctrl+R while idle, then enter the configured exit password on the computer keyboard. Tab cancels. A forced Minecraft reboot can interrupt a program.

If the screen says **Bank check**, run `floppy_v2 --recover` using the installed program name. Sign in as administrator, compare the disk ID, time, bet and payout with the bank log, then answer whether that specific transfer succeeded. Press Enter without an answer if the log is inconclusive. The command records the confirmed outcome locally. For **Prize pending**, insert the original floppy and enter its PIN to collect a confirmed outstanding prize.
