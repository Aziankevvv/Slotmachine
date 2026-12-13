-- Slot machine for the Mavric Pastebin bank server (ComputerCraft / CC:Tweaked).
-- Put this on a separate computer with a monitor, modem, and disk drive.

local BANK_SERVER_ID = 0       -- Set to the computer ID running the bank server.
local ATM_NAME = "slot-machine"
local BET = 1                  -- Bank dollars charged per spin.
local PROTOCOL = "banking"
local COIN_AMOUNT, COIN_RATIO, COIN_NAME = 0, 1, "Floppy Dollar"
local symbols = {"7", "DIA", "EMR", "CHERRY", "BELL", "STAR"}

-- Monitor and drive can be local or exposed through a wired modem network.
local monitorName, driveName, modemSide
for _, name in ipairs(peripheral.getNames()) do
    local kind = peripheral.getType(name)
    if kind == "monitor" and not monitorName then monitorName = name end
    if kind == "drive" and not driveName then driveName = name end
end
-- rednet.open needs the local modem's side, not a remote modem peripheral.
for _, side in ipairs(rs.getSides()) do
    if peripheral.getType(side) == "modem" and not modemSide then modemSide = side end
end
local monitor = monitorName and peripheral.wrap(monitorName)

if not monitor then error("Kein Monitor gefunden (auch nicht im Wired-Modem-Netzwerk).") end
if not driveName then error("Kein Diskettenlaufwerk gefunden (auch nicht im Wired-Modem-Netzwerk).") end
if not modemSide then error("Bitte ein Modem anschliessen.") end
if BANK_SERVER_ID == 0 then error("BANK_SERVER_ID oben im Script auf die ID des Bankservers setzen.") end

rednet.open(modemSide)
monitor.setTextScale(0.5)
local width, height = monitor.getSize()
local cardId, pin, message = nil, "", "Diskette einlegen"
local result = {"?", "?", "?"}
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

local function draw()
    monitor.setBackgroundColor(colors.black)
    monitor.setTextColor(colors.white)
    monitor.clear()
    center(1, "FLOPPY SLOTS", colors.yellow)
    center(2, "Guthaben: Bankkonto auf Diskette", colors.lightGray)
    center(4, "[ " .. result[1] .. " ] [ " .. result[2] .. " ] [ " .. result[3] .. " ]", colors.lime)
    center(6, "Einsatz: $" .. BET .. "   7 7 7 = $10 | DIA = $5 | EMR = $3", colors.white)
    center(7, "Andere Dreier = $2 | Gewinn wird gutgeschrieben", colors.lightGray)
    center(9, message, colors.orange)
    if cardId then center(10, "Karte: " .. tostring(cardId) .. "   PIN: " .. string.rep("*", #pin), colors.cyan) end

    local cellW = math.max(3, math.floor((width - 4) / 3))
    local gap = 1
    local total = cellW * 3 + gap * 2
    local startX = math.max(1, math.floor((width - total) / 2) + 1)
    local y1 = math.max(11, height - 8)
    local labels = {"1", "2", "3", "4", "5", "6", "7", "8", "9", "CLR", "0", "OK"}
    for i, label in ipairs(labels) do
        local row, col = math.floor((i - 1) / 3), (i - 1) % 3
        local x1 = startX + col * (cellW + gap)
        button(x1, y1 + row * 2, x1 + cellW - 1, y1 + row * 2, label,
            label == "OK" and colors.green or (label == "CLR" and colors.red or colors.gray), colors.white)
    end
    button(math.max(1, math.floor((width - 12) / 2)), height - 1,
        math.min(width, math.floor((width - 12) / 2) + 11), height, "SPIN  $" .. BET,
        colors.blue, colors.white)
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
    if a == "7" then return 10 end
    if a == "DIA" then return 5 end
    if a == "EMR" then return 3 end
    return 2
end

local function spin()
    if busy then return end
    if not cardId then message = "Erst Diskette einlegen"; draw(); return end
    if #pin ~= 5 then message = "Bitte zuerst 5-stellige PIN eingeben"; draw(); return end
    busy, message = true, "Einsatz wird gebucht..."
    draw()
    local ok, response = request("wit", BET)
    if not ok then
        busy, message = false, "Abbuchung fehlgeschlagen: " .. response
        draw()
        return
    end

    message = "Viel Glueck!"
    for frame = 1, 18 do
        result = {symbols[math.random(#symbols)], symbols[math.random(#symbols)], symbols[math.random(#symbols)]}
        draw()
        sleep(0.09 + frame * 0.008)
    end
    result = {symbols[math.random(#symbols)], symbols[math.random(#symbols)], symbols[math.random(#symbols)]}
    local win = payout(result[1], result[2], result[3])
    if win > 0 then
        local paid, detail = request("dep", win)
        if paid then message = "GEWONNEN! $" .. win .. " gutgeschrieben (" .. detail .. ")"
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
    local y1 = math.max(11, height - 8)
    for i = 1, 12 do
        local row, col = math.floor((i - 1) / 3), (i - 1) % 3
        local x1 = startX + col * (cellW + gap)
        local top, bottom = y1 + row * 2, y1 + row * 2
        if x >= x1 and x < x1 + cellW and y >= top and y <= bottom then
            local label = ({"1","2","3","4","5","6","7","8","9","CLR","0","OK"})[i]
            if label == "CLR" then pin = ""
            elseif label == "OK" then
                if #pin == 5 then message = "PIN angenommen - SPIN druecken" else message = "PIN muss genau 5 Ziffern haben" end
            elseif #pin < 5 then pin = pin .. label end
            return true
        end
    end
    if y == height and x >= math.floor((width - 12) / 2) and x <= math.floor((width - 12) / 2) + 11 then
        spin()
        return true
    end
    return false
end

draw()
while true do
    local event, side, x, y = os.pullEvent()
    if event == "disk" and side == driveName then
        cardId = disk.getID(driveName)
        pin = ""
        message = cardId and "Diskette erkannt - PIN eingeben" or "Diskette einlegen"
        draw()
    elseif event == "disk_eject" and side == driveName then
        cardId, pin = nil, ""
        message = "Diskette entnommen"
        draw()
    elseif event == "monitor_touch" and side == monitorName then
        if not busy then
            if y == height and x >= math.floor((width - 12) / 2) then spin()
            else hitButton(x, y) end
            draw()
        end
    end
end
