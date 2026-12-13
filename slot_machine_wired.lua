-- Floppy slot machine for the Mavric bank server (ComputerCraft / CC:Tweaked).
-- Install this as a separate program on the casino computer.

local BANK_SERVER_ID = 6829    -- Computer ID running the bank server.
local ATM_NAME = "slot-machine"
local PROTOCOL = "banking"
local COIN_AMOUNT, COIN_RATIO, COIN_NAME = 0, 1, "Floppy Dollar"
local symbols = {"7", "DIA", "BANANA", "CHERRY", "BELL", "STAR"}
local bet, betBuffer = 1, ""
local inputMode = "pin"

-- The monitor and disk drive may be local or exposed through a wired modem network.
local monitorName, driveNames, modemSides
driveNames = {}
modemSides = {}
local function hasType(name, wanted)
    for _, kind in ipairs({peripheral.getType(name)}) do
        if kind == wanted then return true end
    end
    return false
end
for _, name in ipairs(peripheral.getNames()) do
    if hasType(name, "monitor") and not monitorName then monitorName = name end
    if hasType(name, "drive") then table.insert(driveNames, name) end
end
-- rednet.open needs the local modem's side, not a remote modem peripheral.
for _, side in ipairs(rs.getSides()) do
    if hasType(side, "modem") then table.insert(modemSides, side) end
end
local monitor = monitorName and peripheral.wrap(monitorName)

if not monitor then error("No monitor found (including the wired modem network).") end
if #driveNames == 0 then error("No disk drive found (including the wired modem network).") end
if #modemSides == 0 then error("No local modem found.") end
if BANK_SERVER_ID == 0 then error("Set BANK_SERVER_ID to the bank server computer ID.") end

for _, side in ipairs(modemSides) do rednet.open(side) end
monitor.setTextScale(0.5)
local width, height = monitor.getSize()
local cardId, pin, message = nil, "", "Insert a floppy disk"
local balanceValue
local result = {"?", "?", "?"}
local reelOffset = {0, 0, 0}
local compactReels = {{"7", "7", "7"}, {"DIA", "DIA", "DIA"}, {"BANANA", "BANANA", "BANANA"}}
local page = "home"
local busy = false
local compact
local compactNotice

local function center(y, text, color)
    monitor.setTextColor(color or colors.white)
    local x = math.max(1, math.floor((width - #text) / 2) + 1)
    monitor.setCursorPos(x, y)
    monitor.write(text:sub(1, width))
end

local function button(x1, y1, x2, y2, label, bg, fg)
    x1, x2 = math.max(1, x1), math.min(width, x2)
    y1, y2 = math.max(1, y1), math.min(height, y2)
    for y = y1, y2 do
        monitor.setCursorPos(x1, y)
        monitor.setBackgroundColor(bg)
        monitor.setTextColor(fg)
        monitor.write(string.rep(" ", math.max(0, x2 - x1 + 1)))
    end
    local tx = math.max(x1, x1 + math.floor((x2 - x1 + 1 - #label) / 2))
    monitor.setCursorPos(tx, math.floor((y1 + y2) / 2))
    monitor.write(label:sub(1, math.max(0, x2 - tx + 1)))
    monitor.setBackgroundColor(colors.black)
end

local iconPattern = {
    ["7"] = {".YYYYYY", ".....YY", "....YY.", "...YY..", "..YY...", ".YY....", ".YY...."},
    DIA = {"...CCC.", "..CTC..", ".CCTGC.", "CCTGGC.", ".CCGCC.", "..CCC..", "...C..."},
    BANANA = {"....YY.", "...YYYO", "..YYOYO", ".YYOYO.", "..YYO..", "...Y...", "...Y..."},
    CHERRY = {"...LL..", "..LL...", ".RR.RR.", "RRRRRRR", "RRRWRRR", ".RRRRR.", "..RRR.."},
    BELL = {"...YYY.", "..YWWY.", "..YYYY.", ".YYYYY.", ".YYYYY.", ".YYYYY.", "YYYYYYY"},
    STAR = {"...Y...", "..YMY..", "YYYYYYY", ".YMWY..", ".Y...Y.", "Y.....Y", "......."}
}
local iconPalette = {
    Y = colors.yellow, W = colors.white, C = colors.cyan, T = colors.lightBlue,
    G = colors.green, L = colors.lime, D = colors.green, R = colors.red,
    O = colors.orange, M = colors.magenta
}
local shortSymbol = { ["7"] = "7", DIA = "D", BANANA = "A", CHERRY = "C", BELL = "B", STAR = "*" }

local function drawReels()
    local cellW = math.max(3, math.floor((width - 4) / 3))
    local gap = 1
    local total = cellW * 3 + gap * 2
    local startX = math.max(1, math.floor((width - total) / 2) + 1)
    for reel = 1, 3 do
        local x1 = startX + (reel - 1) * (cellW + gap)
        for y = 3, 9 do
            monitor.setCursorPos(x1, y)
            monitor.setBackgroundColor(colors.gray)
            monitor.setTextColor(colors.white)
            monitor.write(string.rep(" ", cellW))
        end
        local pattern = iconPattern[result[reel]] or iconPattern.STAR
        local iconX = x1 + math.floor((cellW - 7) / 2)
        local iconY = 3 + reelOffset[reel]
        for py = 1, 7 do
            local y = iconY + py - 1
            if y >= 3 and y <= 9 then
                for px = 1, 7 do
                    monitor.setCursorPos(iconX + px - 1, y)
                    local pixel = pattern[py]:sub(px, px)
                    monitor.setBackgroundColor(iconPalette[pixel] or colors.gray)
                    monitor.write(" ")
                end
            end
        end
    end
    monitor.setBackgroundColor(colors.black)
end

local function draw()
    monitor.setBackgroundColor(colors.black)
    monitor.setTextColor(colors.white)
    monitor.clear()
    compact = width < 27 or height < 19
    if compact then
        monitor.setBackgroundColor(colors.black)
        monitor.setTextColor(colors.white)
        monitor.clear()
        if page == "pin" or page == "bet" then
            local shown = page == "pin" and string.rep("*", #pin) or betBuffer
            monitor.setCursorPos(1, 1)
            monitor.setTextColor(colors.yellow)
            monitor.write("C" .. shown:sub(1, math.max(0, width - 2)) .. "O")
            center(2, "1 2 3", colors.white)
            center(3, "4 5 6", colors.white)
            center(4, "7 8 9", colors.white)
        elseif page == "spin" then
            center(1, "B$" .. tostring(balanceValue or "---"), colors.lightBlue)
            for row = 1, 3 do
                local line = (shortSymbol[compactReels[1][row]] or "?") .. " " ..
                    (shortSymbol[compactReels[2][row]] or "?") .. " " ..
                    (shortSymbol[compactReels[3][row]] or "?")
                center(row + 1, line, row == 2 and colors.yellow or colors.gray)
            end
        else
            center(1, cardId and ("B$" .. tostring(balanceValue or "---")) or "NO DISK", colors.lightBlue)
            center(2, (shortSymbol[result[1]] or "?") .. " " .. (shortSymbol[result[2]] or "?") .. " " .. (shortSymbol[result[3]] or "?"), colors.yellow)
            center(3, compactNotice or ("BET $" .. bet), compactNotice and colors.orange or colors.white)
            center(4, "P B GO", colors.lime)
        end
        monitor.setBackgroundColor(colors.black)
        return
    end

    center(1, "FLOPPY SLOT MACHINE", colors.yellow)
    center(2, "Balance: $" .. (balanceValue and tostring(balanceValue) or "---") ..
        (cardId and (" | Card " .. tostring(cardId)) or " | Insert floppy"), colors.lightBlue)
    drawReels()
    center(10, "Result: " .. result[1] .. " / " .. result[2] .. " / " .. result[3], colors.yellow)
    center(11, "Bet $" .. bet .. " | 7 x10 D x5 A x3 other x2", colors.white)
    center(12, message, colors.orange)
    if cardId then center(13, "PIN: " .. string.rep("*", #pin) .. (inputMode == "bet" and " | Bet: " .. betBuffer or ""), colors.cyan) end

    local cellW = math.max(3, math.floor((width - 4) / 3))
    local gap = 1
    local total = cellW * 3 + gap * 2
    local startX = math.max(1, math.floor((width - total) / 2) + 1)
    local y1 = math.max(14, height - 5)
    local labels = {"1", "2", "3", "4", "5", "6", "7", "8", "9", "CLR", "0", "OK"}
    for i, label in ipairs(labels) do
        local row, col = math.floor((i - 1) / 3), (i - 1) % 3
        local x1 = startX + col * (cellW + gap)
        button(x1, y1 + row, x1 + cellW - 1, y1 + row, label,
            label == "OK" and colors.green or (label == "CLR" and colors.red or colors.gray), colors.white)
    end
    button(math.max(1, math.floor((width - 12) / 2)), height - 1,
        math.min(width, math.floor((width - 12) / 2) + 11), height, "SPIN  $" .. bet,
        colors.blue, colors.white)
end

local function scanDrives()
    local foundId
    for _, name in ipairs(driveNames) do
        if disk.isPresent(name) then
            foundId = disk.getID(name)
            if foundId ~= nil then break end
        end
    end

    if foundId ~= cardId then
        cardId, pin, balanceValue = foundId, "", nil
        if cardId then
            message, page = "Floppy detected - enter your PIN", "pin"
        else
            message, page = "Floppy removed", "home"
        end
        compactNotice = nil
        draw()
    end
end

local function queryBalance()
    rednet.send(BANK_SERVER_ID,
        {"bal", cardId, ATM_NAME, pin, COIN_AMOUNT, COIN_RATIO, COIN_NAME}, PROTOCOL)
    local sender, response = rednet.receive(PROTOCOL, 5)
    if sender ~= BANK_SERVER_ID or type(response) ~= "table" or response[1] ~= "balR" then
        return false, "No valid reply from bank server"
    end
    return response[2] == true, tostring(response[3])
end

local function request(kind, amount)
    rednet.send(BANK_SERVER_ID,
        {kind, cardId, amount, ATM_NAME, pin, COIN_AMOUNT, COIN_RATIO, COIN_NAME}, PROTOCOL)
    local sender, response = rednet.receive(PROTOCOL, 5)
    if sender ~= BANK_SERVER_ID or type(response) ~= "table" then
        return false, "No reply from bank server"
    end
    local expected = kind == "wit" and "witR" or "depR"
    if response[1] ~= expected then return false, "Invalid reply from bank server" end
    return response[2] == true, tostring(response[3])
end

local function payout(a, b, c)
    if a ~= b or b ~= c then return 0 end
    if a == "7" then return bet * 10 end
    if a == "DIA" then return bet * 5 end
    if a == "BANANA" then return bet * 3 end
    return bet * 2
end

local function spin()
    if busy then return end
    if not cardId then message = "Insert a floppy disk first"; draw(); return end
    if inputMode == "bet" then message = "Confirm the bet first"; draw(); return end
    if #pin ~= 5 then message = "Enter your 5-digit PIN first"; draw(); return end
    if not tonumber(bet) or bet < 1 or bet ~= math.floor(bet) then message = "Bet must be at least $1"; draw(); return end
    busy, message, page = true, "Charging your bet...", "spin"
    draw()
    local ok, response = request("wit", bet)
    if not ok then
        busy, message, page = false, "Bet failed: " .. response, "home"
        compactNotice = "BET FAILED"
        draw()
        return
    end
    balanceValue = tonumber(response)

    message = "Spinning..."
    local targets = {symbols[math.random(#symbols)], symbols[math.random(#symbols)], symbols[math.random(#symbols)]}
    local stopAt, stopped, steps = {20, 30, 40}, {false, false, false}, {0, 0, 0}
    for reel = 1, 3 do
        compactReels[reel] = {symbols[math.random(#symbols)], result[reel], symbols[math.random(#symbols)]}
    end
    for frame = 1, 40 do
        for reel = 1, 3 do
            if not stopped[reel] then
                local remaining = stopAt[reel] - frame
                local interval = remaining > 7 and 1 or (remaining > 3 and 2 or 3)
                if frame >= stopAt[reel] then
                    result[reel], reelOffset[reel], stopped[reel] = targets[reel], 0, true
                    compactReels[reel][2] = targets[reel]
                    compactReels[reel][1] = symbols[math.random(#symbols)]
                    compactReels[reel][3] = symbols[math.random(#symbols)]
                elseif frame % interval == 0 then
                    steps[reel] = steps[reel] + 1
                    reelOffset[reel] = ((steps[reel] - 1) % 13) - 6
                    result[reel] = symbols[math.random(#symbols)]
                    compactReels[reel][3] = compactReels[reel][2]
                    compactReels[reel][2] = compactReels[reel][1]
                    compactReels[reel][1] = symbols[math.random(#symbols)]
                end
            end
        end
        draw()
        sleep(0.08)
    end
    local win = payout(result[1], result[2], result[3])
    if win > 0 then
        local paid, detail = request("dep", win)
        if paid then
            balanceValue = tonumber(detail)
            message = "WIN! $" .. win .. " credited"
            compactNotice = "WIN $" .. win
        else
            message = "Win $" .. win .. "! Payout failed: " .. detail
            compactNotice = "PAYOUT FAIL"
        end
    else
        message = "No win - try again"
        compactNotice = "NO WIN"
    end
    busy, page = false, "home"
    draw()
end

local function hitButton(x, y)
    local cellW = math.max(3, math.floor((width - 4) / 3))
    local gap = 1
    local total = cellW * 3 + gap * 2
    local startX = math.max(1, math.floor((width - total) / 2) + 1)
    local y1 = math.max(14, height - 5)
    for i = 1, 12 do
        local row, col = math.floor((i - 1) / 3), (i - 1) % 3
        local x1 = startX + col * (cellW + gap)
        local top, bottom = y1 + row, y1 + row
        if x >= x1 and x < x1 + cellW and y >= top and y <= bottom then
            local label = ({"1","2","3","4","5","6","7","8","9","CLR","0","OK"})[i]
            if label == "CLR" then
                if inputMode == "bet" then betBuffer = "" else pin = "" end
            elseif label == "OK" then
                if inputMode == "bet" then
                    local newBet = tonumber(betBuffer)
                    if newBet and newBet >= 1 and newBet == math.floor(newBet) then
                        bet = newBet
                        message = "Bet set to $" .. bet
                    else
                        message = "Bet must be a whole amount above $0"
                    end
                    inputMode, betBuffer = "pin", ""
                elseif #pin == 5 then
                    local ok, detail = queryBalance()
                    if ok then
                        balanceValue = tonumber(detail)
                        message = "PIN accepted - balance loaded"
                    else
                        balanceValue = nil
                        message = "PIN or bank server error: " .. detail
                    end
                else
                    message = "PIN must be exactly 5 digits"
                end
            elseif inputMode == "bet" and #betBuffer < 9 then
                betBuffer = betBuffer .. label
            elseif inputMode == "pin" and #pin < 5 then
                pin = pin .. label
            end
            return true
        end
    end
    if y >= height - 1 and x >= math.floor((width - 12) / 2) and x <= math.floor((width - 12) / 2) + 11 then
        spin()
        return true
    end
    return false
end

local function compactInputTouch(x, y)
    local isPin = page == "pin"
    if y == 1 then
        if x <= 1 then
            if isPin then pin = "" else betBuffer = "" end
        elseif x >= width then
            if isPin then
                if #pin == 5 then
                    local ok, detail = queryBalance()
                    if ok then
                        balanceValue = tonumber(detail)
                        message, page, compactNotice = "PIN accepted - balance loaded", "home", nil
                    else
                        balanceValue, message = nil, "PIN or bank server error: " .. detail
                    end
                else
                    message = "PIN must be exactly 5 digits"
                end
            else
                local newBet = tonumber(betBuffer)
                if newBet and newBet >= 1 and newBet == math.floor(newBet) then
                    bet, page, compactNotice = newBet, "home", nil
                    message = "Bet set to $" .. bet
                else
                    message = "Bet must be a whole amount above $0"
                end
            end
        elseif isPin and #pin < 5 then
            pin = pin .. "0"
        elseif not isPin and #betBuffer < 5 then
            betBuffer = betBuffer .. "0"
        end
        return
    end

    if y >= 2 and y <= 4 then
        local column = math.min(3, math.floor((x - 1) * 3 / width) + 1)
        local digit = (y - 2) * 3 + column
        if isPin and #pin < 5 then pin = pin .. tostring(digit)
        elseif not isPin and #betBuffer < 5 then betBuffer = betBuffer .. tostring(digit) end
    end
end

local function diskWatcher()
    while true do
        scanDrives()
        sleep(0.25)
    end
end

local function touchLoop()
    draw()
    while true do
        local event, side, x, y = os.pullEvent()
        if event == "monitor_touch" and side == monitorName and not busy then
            if compact then
                if page == "pin" or page == "bet" then
                    compactInputTouch(x, y)
                elseif y == 4 then
                    local third = math.floor(width / 3)
                    if x <= third then
                        if cardId then page, pin = "pin", "" else message = "Insert a floppy disk first" end
                    elseif x <= third * 2 then
                        page, betBuffer, compactNotice = "bet", "", nil
                    else
                        compactNotice = nil
                        spin()
                    end
                end
            elseif y == 11 then
                inputMode, betBuffer, compactNotice = "bet", "", nil
                message = "Enter bet, then tap OK"
            elseif y == 13 then
                inputMode = "pin"
                message = "Enter PIN, then tap OK"
            elseif y >= height - 1 and x >= math.floor((width - 12) / 2) then
                spin()
            else
                hitButton(x, y)
            end
            draw()
        end
    end
end

-- Polling works with wired-network drives even when their disk events are not forwarded.
parallel.waitForAny(diskWatcher, touchLoop)
