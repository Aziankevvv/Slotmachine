-- Slot machine for the Mavric Pastebin bank server (ComputerCraft / CC:Tweaked).
-- Put this on a separate computer with a monitor, modem, and disk drive.

local BANK_SERVER_ID = 6829    -- Computer ID running the bank server.
local ATM_NAME = "slot-machine"
local PROTOCOL = "banking"
local COIN_AMOUNT, COIN_RATIO, COIN_NAME = 0, 1, "Floppy Dollar"
local symbols = {"7", "DIA", "EMR", "CHERRY", "BELL", "STAR"}
local bet, betBuffer = 1, ""
local inputMode = "pin"

-- Monitor and drive can be local or exposed through a wired modem network.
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

if not monitor then error("Kein Monitor gefunden (auch nicht im Wired-Modem-Netzwerk).") end
if #driveNames == 0 then error("Kein Diskettenlaufwerk gefunden (auch nicht im Wired-Modem-Netzwerk).") end
if #modemSides == 0 then error("Kein lokales Modem gefunden.") end
if BANK_SERVER_ID == 0 then error("BANK_SERVER_ID oben im Script auf die ID des Bankservers setzen.") end

for _, side in ipairs(modemSides) do rednet.open(side) end
monitor.setTextScale(0.5)
local width, height = monitor.getSize()
local cardId, pin, message = nil, "", "Diskette einlegen"
local balanceValue
local result = {"?", "?", "?"}
local reelOffset = {0, 0, 0}
local busy = false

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
    ["7"] = {"11111", "00001", "00010", "00100", "00100"},
    DIA = {"00100", "01110", "11111", "01110", "00100"},
    EMR = {"00100", "01110", "11111", "01110", "00100"},
    CHERRY = {"01010", "11111", "11111", "01110", "00100"},
    BELL = {"00100", "01110", "01110", "01110", "11111"},
    STAR = {"00100", "10101", "01110", "11111", "01010"}
}
local iconColor = {
    ["7"] = colors.yellow, DIA = colors.cyan, EMR = colors.lime,
    CHERRY = colors.red, BELL = colors.orange, STAR = colors.magenta
}

local function drawReels()
    local cellW = math.max(3, math.floor((width - 4) / 3))
    local gap = 1
    local total = cellW * 3 + gap * 2
    local startX = math.max(1, math.floor((width - total) / 2) + 1)
    for reel = 1, 3 do
        local x1 = startX + (reel - 1) * (cellW + gap)
        for y = 3, 7 do
            monitor.setCursorPos(x1, y)
            monitor.setBackgroundColor(colors.gray)
            monitor.setTextColor(colors.white)
            monitor.write(string.rep(" ", cellW))
        end
        local pattern = iconPattern[result[reel]] or iconPattern.STAR
        local color = iconColor[result[reel]] or colors.white
        local iconX = x1 + math.floor((cellW - 5) / 2)
        local iconY = 3 + reelOffset[reel]
        for py = 1, 5 do
            local y = iconY + py - 1
            if y >= 3 and y <= 7 then
                for px = 1, 5 do
                    monitor.setCursorPos(iconX + px - 1, y)
                    monitor.setBackgroundColor(pattern[py]:sub(px, px) == "1" and color or colors.gray)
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
    center(1, "FLOPPY SLOTS", colors.yellow)
    center(2, "Guthaben: $" .. (balanceValue and tostring(balanceValue) or "---"), colors.lightBlue)
    drawReels()
    center(8, "Ergebnis: " .. result[1] .. " / " .. result[2] .. " / " .. result[3], colors.yellow)
    center(9, "Einsatz: $" .. bet .. " (tippen) | 7 x10 DIA x5 EMR x3", colors.white)
    center(10, message, colors.orange)
    if cardId then
        center(11, "Karte " .. tostring(cardId) .. "  PIN " .. string.rep("*", #pin) ..
            (inputMode == "bet" and "  Einsatz " .. betBuffer or ""), colors.cyan)
    end

    local cellW = math.max(3, math.floor((width - 4) / 3))
    local gap = 1
    local total = cellW * 3 + gap * 2
    local startX = math.max(1, math.floor((width - total) / 2) + 1)
    local y1 = math.max(12, height - 7)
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
        if cardId then message = "Diskette erkannt - PIN eingeben"
        else message = "Diskette entnommen" end
        draw()
    end
end

local function queryBalance()
    rednet.send(BANK_SERVER_ID,
        {"bal", cardId, ATM_NAME, pin, COIN_AMOUNT, COIN_RATIO, COIN_NAME}, PROTOCOL)
    local sender, response = rednet.receive(PROTOCOL, 5)
    if sender ~= BANK_SERVER_ID or type(response) ~= "table" or response[1] ~= "balR" then
        return false, "Keine gueltige Antwort vom Bankserver"
    end
    return response[2] == true, tostring(response[3])
end

local function request(kind, amount)
    rednet.send(BANK_SERVER_ID,
        {kind, cardId, amount, ATM_NAME, pin, COIN_AMOUNT, COIN_RATIO, COIN_NAME}, PROTOCOL)
    local sender, response = rednet.receive(PROTOCOL, 5)
    if sender ~= BANK_SERVER_ID or type(response) ~= "table" then
        return false, "Keine Antwort vom Bankserver"
    end
    local expected = kind == "wit" and "witR" or "depR"
    if response[1] ~= expected then return false, "Ungueltige Antwort vom Bankserver" end
    return response[2] == true, tostring(response[3])
end

local function payout(a, b, c)
    if a ~= b or b ~= c then return 0 end
    if a == "7" then return bet * 10 end
    if a == "DIA" then return bet * 5 end
    if a == "EMR" then return bet * 3 end
    return bet * 2
end

local function spin()
    if busy then return end
    if not cardId then message = "Erst Diskette einlegen"; draw(); return end
    if inputMode == "bet" then message = "Einsatz zuerst mit OK bestaetigen"; draw(); return end
    if #pin ~= 5 then message = "Bitte zuerst 5-stellige PIN eingeben"; draw(); return end
    if not tonumber(bet) or bet < 1 or bet ~= math.floor(bet) then message = "Einsatz muss mindestens $1 sein"; draw(); return end
    busy, message = true, "Einsatz wird gebucht..."
    draw()
    local ok, response = request("wit", bet)
    if not ok then
        busy, message = false, "Abbuchung fehlgeschlagen: " .. response
        draw()
        return
    end
    balanceValue = tonumber(response)

    message = "Walzen drehen..."
    local targets = {symbols[math.random(#symbols)], symbols[math.random(#symbols)], symbols[math.random(#symbols)]}
    local stopAt, stopped, steps = {18, 27, 36}, {false, false, false}, {0, 0, 0}
    for frame = 1, 36 do
        for reel = 1, 3 do
            if not stopped[reel] then
                local remaining = stopAt[reel] - frame
                local interval = remaining > 7 and 1 or (remaining > 3 and 2 or 3)
                if frame >= stopAt[reel] then
                    result[reel], reelOffset[reel], stopped[reel] = targets[reel], 0, true
                elseif frame % interval == 0 then
                    steps[reel] = steps[reel] + 1
                    reelOffset[reel] = ((steps[reel] - 1) % 9) - 4
                    result[reel] = symbols[math.random(#symbols)]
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
            message = "GEWONNEN! $" .. win .. " gutgeschrieben"
        else message = "Gewinn $" .. win .. "! Auszahlung fehlgeschlagen: " .. detail end
    else
        message = "Kein Gewinn. Nochmal?"
    end
    busy = false
    draw()
end

local function hitButton(x, y)
    local cellW = math.max(3, math.floor((width - 4) / 3))
    local gap = 1
    local total = cellW * 3 + gap * 2
    local startX = math.max(1, math.floor((width - total) / 2) + 1)
    local y1 = math.max(12, height - 7)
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
                        message = "Einsatz auf $" .. bet .. " gesetzt"
                    else
                        message = "Einsatz muss eine ganze Zahl ab $1 sein"
                    end
                    inputMode, betBuffer = "pin", ""
                elseif #pin == 5 then
                    local ok, detail = queryBalance()
                    if ok then
                        balanceValue = tonumber(detail)
                        message = "PIN korrekt - Kontostand geladen"
                    else
                        balanceValue = nil
                        message = "PIN/Bankserver Fehler: " .. detail
                    end
                else
                    message = "PIN muss genau 5 Ziffern haben"
                end
            elseif inputMode == "bet" and #betBuffer < 9 then
                betBuffer = betBuffer .. label
            elseif inputMode == "pin" and #pin < 5 then
                pin = pin .. label
            end
            return true
        end
    end
    if y == height and x >= math.floor((width - 12) / 2) and x <= math.floor((width - 12) / 2) + 11 then
        spin()
        return true
    end
    return false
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
            if y == 9 then
                inputMode, betBuffer = "bet", ""
                message = "Einsatz-Ziffern tippen, dann OK"
            elseif y == 11 then
                inputMode = "pin"
                message = "PIN-Ziffern tippen, dann OK"
            elseif y == height and x >= math.floor((width - 12) / 2) then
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
