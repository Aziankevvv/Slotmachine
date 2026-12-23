-- Floppy Slots / Black Diamond. One playable cabinet hosts the shared jackpot.
-- First start: floppy_v2 host <other IDs...> or floppy_v2 join <host ID>
-- On a shared cable network, set MONITOR and DRIVE for this cabinet.
-- Host only. Add this many dollars once when the game starts. No bank debit.
local JACKPOT_BONUS = 0       -- Example: 5000 adds $5,000 to the existing jackpot.
local JACKPOT_BONUS_ID = 1    -- Increase to 2, 3, ... for each new bonus.

local BANK_SERVER_ID = 6829
local ATM_NAME = "floppy-slots"
local BANK_PROTOCOL = "banking"
local MONITOR, DRIVE = nil, nil
local LEADERBOARD_ID = nil -- nil broadcasts results to the casino leaderboard
local EXIT_PASSWORD = "Filipp"
local SOUND_VOLUME = 3
local BASE_BET, MAX_BET = 5, 2000
local SPIN_LIMIT = 250
local COOLDOWN_MS = 15 * 60 * 1000
local STATE_FILE = "/.floppy_slots_v2"
local POOL_IN, POOL_OUT = "floppy_jackpot_request_v1", "floppy_jackpot_state_v1"
local computer = os.getComputerID()
local LB, ACK = "casino_leaderboard_v1", "casino_leaderboard_ack_v1"
local args = {...}
local floor, ceil, min, max, abs = math.floor, math.ceil, math.min, math.max, math.abs
local function now() return os.epoch("utc") end
local function integer(x)
    return type(x) == "number" and x >= 0 and x <= 9007199254740991 and x == floor(x)
end
local function digits(x) return string.format("%.0f", x) end
local function cash(n)
    if not n then return "---" end
    local whole = digits(floor(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return "$" .. whole .. (n % 1 ~= 0 and string.format("%.2f", n % 1):sub(2) or "")
end

local SYMBOL = {"Cherry", "Lemon", "Bell", "Diamond", "Seven", "Black gem"}
local FACTOR = {2, 3, 5, 20, 50}
local BLACK = 6
-- One independent draw per row, with columns in SYMBOL order.
-- Black triple: (4/325)(1/64)(13/25) = 1/10000.
-- For each ordinary symbol with old weight w in {30,25,18,12,5}, the
-- product of its three probabilities is still (7/15) * (w/90)^3.
local STRIPS = {
    { 960,  800,  585, 384, 160,   36}, -- 36/2925 = 4/325
    { 210,  175,  126,  84,  35,   10}, -- 10/640  = 1/64
    {1950, 1625, 1152, 780, 325, 6318}  -- 6318/12150 = 13/25
}
local totals = {}
for i,row in ipairs(STRIPS) do
    local total = 0
    for j=1,BLACK do total = total + row[j] end
    totals[i] = total
end

local function roll(i)
    local ticket = math.random(totals[i])
    for j,weight in ipairs(STRIPS[i]) do
        ticket = ticket - weight
        if ticket <= 0 then return j end
    end
end

local function outcome(reels, bet, pot)
    if reels[1] ~= reels[2] or reels[2] ~= reels[3] then return 0 end
    return reels[1] == BLACK and pot or bet * FACTOR[reels[1]]
end
local function blackTriple(r)
    return r.reels[1]==BLACK and r.reels[2]==BLACK and r.reels[3]==BLACK
end

local function readFile(path)
    local f = assert(fs.open(path, "r"), "Cannot read " .. path)
    local data = f.readAll()
    f.close()
    return data
end
local function writeFile(path, data)
    local f = assert(fs.open(path, "w"), "Cannot write " .. path)
    local ok, err = pcall(f.write, data)
    f.close()
    assert(ok, err)
    assert(readFile(path) == data, "Storage check failed for " .. path)
end

-- A verified replacement is written before moving the old file out of the way.
-- No PIN, account credit or player-controlled pot is stored on the floppy.
local function replace(path, data)
    local tmp, bak = path..".next", path..".bak"
    writeFile(tmp, data)
    if fs.exists(bak) then fs.delete(bak) end
    if fs.exists(path) then fs.move(path, bak) end
    fs.move(tmp, path)
end

local function restore(path)
    if fs.exists(path) then return true end
    if fs.exists(path..".next") then fs.move(path..".next", path)
    elseif fs.exists(path..".bak") then fs.move(path..".bak", path)
    else return false end
    return true
end

local ledger = {pot=0, seq=0, outbox={}}
if restore(STATE_FILE) then
    ledger = textutils.unserialize(readFile(STATE_FILE))
    assert(type(ledger) == "table" and integer(ledger.pot) and integer(ledger.seq)
        and type(ledger.outbox) == "table", "Invalid slot ledger. Check the backup and bank log.")
    local r = ledger.pending
    if r then
        assert(integer(r.id) and integer(r.bet) and r.bet >= BASE_BET and r.bet <= MAX_BET
            and type(r.reels) == "table" and integer(r.prize)
            and (r.phase=="charge" or r.phase=="credit" or r.phase=="due"
                or r.phase=="sync" or r.phase=="paid"),
            "Invalid pending round. Check the bank log.")
        for i=1,3 do assert(SYMBOL[r.reels[i]], "Invalid reel record") end
        if r.serial then
            assert(ledger.pool and integer(r.serial) and r.serial>0, "Invalid jackpot round")
            local waiting=r.phase=="charge" or r.phase=="sync"
            assert((waiting and r.prize==0) or (not waiting and
                (blackTriple(r) and r.prize>=r.bet or not blackTriple(r) and r.prize==outcome(r.reels,r.bet,0))),
                "Invalid shared prize record")
            assert(r.phase~="paid" or blackTriple(r), "Only black diamonds can clear the jackpot")
        else
            assert(not ledger.pool and r.prize==outcome(r.reels,r.bet,ledger.pot+(r.phase=="charge" and r.bet or 0)),
                "Invalid old prize record. Check the bank log.")
        end
    end
end
local function save()
    replace(STATE_FILE, textutils.serialize(ledger))
end

local function funded()
    local r = ledger.pending
    assert(r.phase == "charge")
    if r.serial then
        r.phase="sync"
    else
        -- An outstanding bank operation from before the network upgrade.
        ledger.pot=ledger.pot+r.bet
        r.phase="due"
    end
    save()
end

local function settle(newBalance)
    local r = ledger.pending
    assert(r.phase=="credit" or r.phase=="paid" or (r.phase=="due" and r.prize==0))
    if blackTriple(r) then
        if r.serial then assert(r.phase=="paid")
        else ledger.pot=0 end
    end
    ledger.seq = max(ledger.seq + 1, now())
    ledger.outbox[#ledger.outbox+1] = {
        id=tostring(os.getComputerID())..":"..digits(ledger.seq), game="Slot Machine",
        account=r.id, name=r.name, bet=r.bet, payout=r.prize, balance=newBalance, time=now()
    }
    ledger.pending = nil
    save()
end

local function recordCredit(balance)
    local r=ledger.pending
    if not (r.serial and blackTriple(r)) then return false end
    -- Persist the bank confirmation before asking the host to release the award.
    r.phase,r.newBalance="paid",balance
    save()
    return true
end

-- The bank has no transaction identifiers. Never guess or resend on timeout.
local function recover()
    write("Administrator password: ")
    if read("*") ~= EXIT_PASSWORD then print("Access denied") return end
    local r = ledger.pending
    if not r then print("No unresolved round.") return end
    if r.phase=="sync" or r.phase=="paid" then
        print("Bank confirmed. Start the game to reconnect to the jackpot host.")
        return
    end
    print("Check the bank log for disk "..r.id)
    local prize=r.phase=="charge" and r.serial and "pending" or cash(r.prize)
    print("Bet "..cash(r.bet).."   Prize "..prize)
    print("UTC ms "..digits(r.time).." / "..r.phase)
    if r.phase == "due" then
        if r.prize == 0 then settle() print("Round closed.")
        else print("Insert the original card and enter its PIN to collect.") end
        return
    end
    local debit = r.phase == "charge"
    print(debit and "Was the bet withdrawn?" or "Was the prize credited?")
    print("Type YES or NO only after checking.")
    local answer = read()
    if answer == "YES" then
        if debit then funded() if r.phase=="due" and r.prize==0 then settle() end
        elseif not recordCredit() then settle() end
    elseif answer == "NO" then
        if debit then ledger.pending = nil else r.phase = "due" end
        save()
    else print("Cancelled.") return end
    print("Updated locally. No bank request sent.")
end
if args[1] == "--recover" then recover() return end
if ledger.pending and ledger.pending.phase=="due" and ledger.pending.prize==0 then settle() end

-- The host plays too. It alone writes the shared total. Each member keeps
-- one numbered transaction outstanding, so delivery retries are idempotent.
local pool=ledger.pool
local function deviceId(s)
    local n=tonumber(s)
    assert(integer(n) and n~=BANK_SERVER_ID, "Use a slot computer ID, not the bank ID")
    return n
end
local function configure()
    local cmd=args[1]
    if not pool and ledger.pending then
        print("Finish the old bank round, then restart to link the jackpot.")
        return
    end
    if not pool and cmd~="host" and cmd~="join" then
        print("This slot computer is "..computer)
        print("On ONE cabinet type host and the other IDs.")
        print("On each other cabinet type join and the host ID.")
        write("Jackpot setup > ")
        local words={}
        for word in read():gmatch("%S+") do words[#words+1]=word end
        args,cmd=words,words[1]
    end
    if cmd=="host" or cmd=="join" then
        local host=cmd=="host" and computer or deviceId(args[2])
        assert(cmd~="join" or (host~=computer and not args[3]), "Use join with one other computer ID")
        assert(not pool or pool.host==host, "This cabinet is already linked to host "..tostring(pool and pool.host))
        if not pool then
            pool={host=host,serial=0,key=tostring(computer).."-"..digits(now())}
            ledger.pool=pool
            if host==computer then
                pool.epoch=pool.key
                pool.book={total=ledger.pot,revision=1,members={}}
                pool.book.members[tostring(computer)]={key=pool.key,serial=0}
                ledger.pot=0
            end
        end
        if host==computer then
            for i=2,#args do
                local id=tostring(deviceId(args[i]))
                pool.book.members[id]=pool.book.members[id] or {}
            end
        end
        save()
    end
    assert(pool and integer(pool.host) and integer(pool.serial) and type(pool.key)=="string",
        "Start with host and the other IDs, or join and the host ID")
    if pool.host==computer then
        assert(pool.book and integer(pool.book.total) and integer(pool.book.revision)
            and pool.book.members[tostring(computer)].key==pool.key, "Check jackpot host data")
    else
        assert(not pool.book, "Start the jackpot host on its original computer")
    end
    print("Slot "..computer.." / Jackpot host "..pool.host)
end
configure()
local book=pool and pool.book
local shared={revision=-1,expires=0,nextSend=0}
local function connected()
    return pool and pool.epoch and shared.total~=nil and now()<shared.expires
end
local function poolText()
    if connected() then return cash(shared.total) end
    return pool and "Linking..." or "Restart"
end
local function syncing()
    local r=ledger.pending
    return r and (r.phase=="sync" or r.phase=="paid")
end
local function publish(id,member)
    if not member.key then return end
    local msg={epoch=pool.epoch,key=member.key,revision=book.revision,total=book.total,
        serial=member.serial,bet=member.bet,award=member.award,paid=member.paid}
    pcall(rednet.send,tonumber(id),msg,POOL_OUT)
end
local function publishAll()
    for id,member in pairs(book.members) do publish(id,member) end
end
local function applyJackpotBonus()
    if not book or JACKPOT_BONUS == 0 then return end
    local amount, id = JACKPOT_BONUS, JACKPOT_BONUS_ID
    if not integer(amount) or not integer(id) or id < 1 then
        print("Bonus skipped. Use a positive whole amount and ID.")
        return
    end
    local last = book.lastBonusId or 0
    if id <= last then
        print("Bonus skipped. Last applied ID: "..digits(last))
        return
    end
    local total = book.total + amount
    if not integer(total) or tonumber(tostring(total)) ~= total or tonumber(tostring(id)) ~= id then
        print("Bonus skipped. Amount or ID too large.")
        return
    end
    -- Save the bonus ID with the total. Paying a jackpot never clears this ID.
    book.total, book.lastBonusId = total, id
    book.revision = book.revision + 1
    save()
    print("Bonus #"..digits(id).." added "..cash(amount)..". Jackpot "..cash(total))
end
local function handlePool(sender,m)
    if not book or type(m)~="table" or type(m.key)~="string" or #m.key>64 then return end
    local id=tostring(sender)
    local member=book.members[id]
    if not member or (member.key and member.key~=m.key) then return end
    local changed=false
    if m.op=="link" then
        if not member.key then
            if not integer(m.seed) or not integer(book.total+m.seed) then return end
            member.key,member.serial=m.key,0
            book.total=book.total+m.seed
            changed=true
        end
    elseif not member.key or m.epoch~=pool.epoch then return
    elseif m.op=="bet" and m.serial==member.serial+1 then
        if (member.award or 0)>0 and not member.paid then return end
        if not integer(m.bet) or m.bet<BASE_BET or m.bet>MAX_BET or m.bet%BASE_BET~=0
            or not integer(book.total+m.bet) or type(m.black)~="boolean" then return end
        local reserved=0
        for _,other in pairs(book.members) do
            if not other.paid then reserved=reserved+(other.award or 0) end
        end
        book.total=book.total+m.bet
        member.serial,member.bet,member.paid=m.serial,m.bet,false
        member.award=m.black and book.total-reserved or 0
        changed=true
    elseif m.op=="paid" and m.serial==member.serial and (member.award or 0)>0
        and not member.paid and member.award==m.award then
        -- Only this particular confirmed black triple releases its reservation.
        assert(book.total>=member.award,"Invalid jackpot reservation")
        book.total=book.total-member.award
        member.paid=true
        changed=true
    end
    if changed then
        book.revision=book.revision+1
        save()
        publishAll()
    else
        publish(id,member)
    end
end
local function syncPool()
    if not pool or now()<shared.nextSend then return end
    local r=ledger.pending
    local m={key=pool.key,epoch=pool.epoch,op="read"}
    if not pool.epoch then
        m.op,m.seed="link",ledger.pot
    elseif syncing() then
        m.serial=r.serial
        if r.phase=="sync" then
            m.op,m.bet,m.black="bet",r.bet,blackTriple(r)
        else m.op,m.award="paid",r.prize end
    end
    shared.nextSend=now()+(m.op=="read" and 2000 or 750)
    pcall(rednet.send,pool.host,m,POOL_IN)
end

local function findDevice(kind, preferred)
    if preferred then
        if peripheral.getType(preferred) == kind then return preferred end
        return nil
    end
    for _,name in ipairs(peripheral.getNames()) do
        if peripheral.getType(name) == kind then return name end
    end
end
local monitorArg=args[1]~="host" and args[1]~="join" and args[1] or nil
local monitorName = assert(findDevice("monitor", MONITOR or monitorArg), "Connect an Advanced Monitor")
local mon = peripheral.wrap(monitorName)
assert(mon.isColor(), "An Advanced Monitor is required")
local speakerName = findDevice("speaker", "right") or findDevice("speaker")
local speaker = speakerName and peripheral.wrap(speakerName)
local modem = findDevice("modem", "left") or findDevice("modem")
assert(modem, "Connect the wireless modem on the left")
rednet.open(modem)
math.randomseed((now() + os.getComputerID()*65537) % 2147483647)

local state = {
    pin="", bet=BASE_BET, auto=false, status="", reels={1,BLACK,5},
    frame=0, buttons={}, drive=DRIVE
}
local function stopAuto()
    state.auto, state.nextSpin = false, nil
end
local function locked()
    return ledger.pending and ledger.pending.phase ~= "due" and not state.request and not syncing()
end
local function busy() return state.request or state.spin or syncing() end

local function loadLimit(path)
    if not restore(path) then return {count=0, deadline=0} end
    local a,b = readFile(path):match("^(%d+),(%d+)%s*$")
    a,b = tonumber(a), tonumber(b)
    assert(integer(a) and integer(b) and a <= SPIN_LIMIT and (a < SPIN_LIMIT or b>0),
        "Invalid floppy counter")
    -- Retain a running 50-spin break on upgrade, including its original deadline.
    if a==50 and b>0 then a=SPIN_LIMIT end
    return {count=a, deadline=b}
end
local function remaining(limit)
    if not limit then return 0,0 end
    if limit.deadline>0 and now()>=limit.deadline then return SPIN_LIMIT,0 end
    if limit.count>=SPIN_LIMIT then return 0,ceil((limit.deadline-now())/1000) end
    return SPIN_LIMIT-limit.count,0
end
local function limitText(short)
    if not state.id then return "" end
    if not state.limit then return "Check disk" end
    local n,t = remaining(state.limit)
    if t>0 then return string.format("Break %02d:%02d",floor(t/60),t%60) end
    return (short and "" or "Spins left ")..n.."/"..SPIN_LIMIT
end
local function changeDisk(id,drive,path)
    stopAuto()
    state.id,state.drive,state.path = id,drive,path
    state.pin,state.balance,state.name,state.limit = "",nil,nil,nil
    state.bet,state.info,state.status = BASE_BET,false,""
    state.session = (state.session or 0)+1
    if id then
        local ok,label=pcall(disk.getLabel,drive)
        if ok and type(label)=="string" then state.name=label:sub(1,100) end
        if path then
            local good,val=pcall(loadLimit,path)
            if good then state.limit=val end
        end
        if not state.limit then state.status="Check floppy storage" end
    end
    if not busy() then state.reels={1,BLACK,5} state.win=nil end
end
local function pollDisk()
    local drive=state.drive
    if not drive or peripheral.getType(drive)~="drive" then drive=findDevice("drive",DRIVE) end
    local id,path
    if drive then
        local ok,v=pcall(disk.getID,drive)
        if ok and integer(v) then
            id=v
            local mounted,mount=pcall(disk.getMountPath,drive)
            if mounted and mount then path=fs.combine(mount,".slot_spin_limit") end
        end
    end
    if id~=state.id or path~=state.path or drive~=state.drive then changeDisk(id,drive,path) end
end
local function writeLimit(limit)
    if not state.path or disk.getID(state.drive)~=state.id then error("Floppy changed") end
    local mount = disk.getMountPath(state.drive)
    assert(mount and fs.combine(mount,".slot_spin_limit")==state.path,"Mount changed")
    replace(state.path, digits(limit.count)..","..digits(limit.deadline))
    state.limit=limit
end

-- Native 2 by 3 mosaic pixels. Text is laid over the finished drawing at
-- monitor resolution so labels keep all the detail of the built-in font.
local palette = {
    ["f"]=0x04070f, ["7"]=0x0b162c, ["a"]=0x112748, ["8"]=0x30537b,
    ["b"]=0x204cb0, ["9"]=0x209bea, ["3"]=0x7edcff, ["2"]=0xb9cdeb,
    ["0"]=0xfffaf0, ["4"]=0xffd05a, ["1"]=0xf09629, ["c"]=0x9a511b,
    ["e"]=0xe0374c, ["6"]=0xff8590, ["5"]=0x52e7a5, ["d"]=0x086754
}
local W,H,P,Q
local px,overlay,previous = {},{},{}
local mosaic,cacheSize={},0
local function resize()
    mon.setTextScale(0.5)
    W,H=mon.getSize()
    P,Q=W*2,H*3
    previous={}
    for key,rgb in pairs(palette) do
        mon.setPaletteColor(2^tonumber(key,16),floor(rgb/65536)/255,floor(rgb/256)%256/255,rgb%256/255)
    end
    mon.setCursorBlink(false)
    for y=1,Q do px[y]={} end
end
local function dot(x,y,c)
    if x>=1 and y>=1 and x<=P and y<=Q then px[y][x]=c end
end
local function rect(x,y,w,h,c)
    for v=max(1,y),min(Q,y+h-1) do
        local row=px[v]
        for u=max(1,x),min(P,x+w-1) do row[u]=c end
    end
end
local function panel(x,y,w,h,body,edge)
    rect(x+1,y,w-2,h,edge)
    rect(x,y+1,w,h-2,edge)
    rect(x+1,y+1,w-2,h-2,body)
end
local function star(x,y,r,c)
    rect(x-r,y,2*r+1,1,c)
    rect(x,y-r,1,2*r+1,c)
    dot(x,y,"0")
end
local function text(x,y,s,ink,paper)
    if y<1 or y>H then return end
    overlay[y]=overlay[y] or {}
    for i=1,#s do
        local col=x+i-1
        if col>=1 and col<=W then overlay[y][col]={s:sub(i,i),ink or "0",paper or "7"} end
    end
end
local function middle(y,s,ink,paper,left,right)
    left,right=left or 1,right or W
    local width=right-left+1
    s=s:sub(1,width)
    text(left+floor((width-#s)/2),y,s,ink,paper)
end
local function band(y,c)
    rect(1,y*3-2,P,3,c)
end

-- Each mosaic cell can display two inks. Keep both light and dark facets
-- when a sloped edge crosses several shades in the same character.
local distance={}
for a,x in pairs(palette) do
    distance[a]={}
    for b,y in pairs(palette) do
        local r,g,z=floor(x/65536)-floor(y/65536),floor(x/256)%256-floor(y/256)%256,x%256-y%256
        distance[a][b]=r*r+g*g*1.35+z*z
    end
end
local function encode(a,b,c,d,e,f)
    if a==b and a==c and a==d and a==e and a==f then return " ",a,a end
    local key=a..b..c..d..e..f
    local hit=mosaic[key]
    if hit then return hit[1],hit[2],hit[3] end
    local list={a,b,c,d,e,f}
    local unique,count={},{}
    for i=1,6 do
        local col=list[i]
        if not count[col] then unique[#unique+1]=col end
        count[col]=(count[col] or 0)+1
    end
    local base,accent,best=unique[1],unique[2],math.huge
    if #unique>2 then
        for i=1,#unique-1 do
            for j=i+1,#unique do
                local u,v,cost=unique[i],unique[j],0
                for _,k in ipairs(unique) do
                    cost=cost+count[k]*min(distance[u][k],distance[v][k])
                end
                if cost<best then base,accent,best=u,v,cost end
            end
        end
        for i=1,6 do
            local k=list[i]
            list[i]=distance[base][k]<distance[accent][k] and base or accent
        end
    end
    local invert=list[6]==accent
    local mask=0
    for i=1,5 do if (list[i]==accent)~=invert then mask=mask+2^(i-1) end end
    if invert then base,accent=accent,base end
    local ch=string.char(128+mask)
    if cacheSize>4096 then mosaic,cacheSize={},0 end
    mosaic[key]={ch,accent,base}
    cacheSize=cacheSize+1
    return ch,accent,base
end
local function flush()
    for y=1,H do
        local a,b,c=px[y*3-2],px[y*3-1],px[y*3]
        local t,fg,bg={},{},{}
        local letters=overlay[y]
        for x=1,W do
            local x2=x*2
            local l=letters and letters[x]
            if l then t[x],fg[x],bg[x]=l[1],l[2],l[3]
            else t[x],fg[x],bg[x]=encode(a[x2-1],a[x2],b[x2-1],b[x2],c[x2-1],c[x2]) end
        end
        local s,i,p=table.concat(t),table.concat(fg),table.concat(bg)
        local stamp=s..i..p
        if previous[y]~=stamp then
            mon.setCursorPos(1,y)
            mon.blit(s,i,p)
            previous[y]=stamp
        end
    end
end

-- Original miniature enamel icons. The decorative face of the gem is
-- shared by the ice diamond and the black, gold-rimmed jackpot diamond.
local art={
{
".........dd5555...",
"........d55555d...",
".......ddddd5d....",
"......dd.d........",
".....dd..dd.......",
"....dd....d.......",
"....d.....dd......",
"..eeeeee...d......",
".e6600eee.eeeeee..",
"e6006eeeeee660eee.",
"e66eeeeeee6006eeee",
"eeeeeeeeee66eeeeee",
"eeeeeeeecceeeeeeee",
".eeeeeecc.eeeeeeee",
"..eecccc..eeeeeecc",
"...........eecccc.",
},
{
"..........d55d....",
"........d555d.....",
"........ddddd.....",
"....44444444......",
"..444000444444....",
".444000444444444..",
".4400444444444444.",
"444444444444444411",
"144444444444444411",
".1444444444444411.",
".1144444444441111.",
"..11144444111111..",
"....1111111111....",
"......cccccc......",
},
{
".......1441.......",
".......4004.......",
".....14444441.....",
"....4400444441....",
"...440044444411...",
"...440444444411...",
"...444444444411...",
"...444444444411...",
"..14444444444111..",
"..44444444444111..",
".1444444444444111.",
"144444444444444411",
"400000444444444441",
"111111111111111111",
".......4441.......",
".......1111.......",
},
{
"....3333333333....",
"...300039930003...",
"..30003999930003..",
".3000399999930003.",
"300033333333330003",
"033333300003333330",
".9933399009933399.",
"..99333933993399..",
"...993393393399...",
"....9933939339....",
".....99333399.....",
"......993399......",
".......9339.......",
"........33........",
},
{
".4444444444444444.",
".40000000000000041",
".40eeeeeeeeeeeee41",
".4ee66666666eeee41",
".4ee4444444eeee41.",
".4441....44eee41..",
"........44eee41...",
".......44eee41....",
"......44eee41.....",
".....44eee41......",
".....4eee641......",
"....44eee41.......",
"....4eee641.......",
"...44eee641.......",
"...44444441.......",
"....1111111.......",
},
{
"....4444444444....",
"...400000000004...",
"..40ff88ff88ff14..",
".40ff8ff88ff8ff14.",
"40ff8ffffffff8ff14",
"404444444444444414",
".4fff8ffffff8fff4.",
"..4ff88ffff88ff4..",
"...4ff8ffff8ff4...",
"....4ff8ff8ff4....",
".....4f8ff8f4.....",
"......4f88f4......",
".......4ff4.......",
"........44........",
}
}
local function icon(id,cx,cy,top,bottom,width,height)
    local src=art[id]
    local sw,sh=min(18,width),min(#src,height)
    local ox,oy=cx-floor(sw/2),cy-floor(sh/2)
    for y=max(0,top-oy),min(sh-1,bottom-oy) do
        local s=src[1+floor(y*(#src-1)/max(1,sh-1)+0.5)]
        for x=0,sw-1 do
            local col=1+floor(x*17/max(1,sw-1)+0.5)
            local h=s:sub(col,col)
            if h~="." then dot(ox+x,oy+y,h) end
        end
    end
end
local numbers={
    ["0"]={14,17,17,17,17,17,14},["1"]={4,12,4,4,4,4,14},
    ["2"]={14,17,1,2,4,8,31},["3"]={30,1,1,14,1,1,30},
    ["4"]={2,6,10,18,31,2,2},["5"]={31,16,16,30,1,17,14},
    ["6"]={6,8,16,30,17,17,14},["7"]={31,1,2,4,8,8,8},
    ["8"]={14,17,17,14,17,17,14},["9"]={14,17,17,15,1,2,12},
    ["$"]={4,15,20,14,5,30,4},[","]={0,0,0,0,0,4,8}
}
local function moneyArt(y,s)
    local w=6*#s-1
    rect(2,y-1,P-2,9,"7")
    if w>P-6 then middle(floor((y+3)/3)+1,s,"4") return end
    local start=floor((P-w)/2)+1
    for n=1,#s do
        local face=numbers[s:sub(n,n)]
        for v=1,7 do
            for u=0,4 do
                if floor(face[v]/2^(4-u))%2==1 then
                    dot(start+(n-1)*6+u,y+v-1,v==7 and "1" or "4")
                end
            end
        end
    end
    for _,side in ipairs({-1,1}) do
        local x=side<0 and start-5 or start+w+4
        if x>=6 and x<=P-5 then
            star(x,y+3,1+floor(state.frame/5)%2,"4")
            local len=min(x-3,P-x-2)
            for i=4,len do dot(x+i*side,y+3,i%5==floor(state.frame/2)%5 and "4" or "8") end
        end
    end
end

local function background()
    overlay,state.buttons={},{}
    rect(1,1,P,Q,"7")
    local t=state.frame
    -- Slow moving blue waves and small light points behind the cabinet.
    for i=0,3 do
        for x=1,P do
            local y=floor(Q*(.17+.19*i)+3*math.sin(x/8+t/11+i*2))
            dot(x,y,"a")
            dot(x,y+2,"a")
            if (x-i*8-t)%31<3 then dot(x,y,"8") end
        end
    end
    for i=1,floor(W*H/18) do
        local x=(i*41+floor(t/(i%3+2)))%P+1
        local y=(17*i+floor(t/4))%Q+1
        dot(x,y,(i+t)%17==0 and "3" or "8")
    end
end

local function button(id,x,y,w,h,label,body,ink,edge)
    local l,t=2*x-1,3*y-2
    if h>=3 then
        panel(l,t,2*w,3*h,body,edge or "8")
        rect(l+2,t+1,2*w-4,1,body)
    else
        rect(l,t,2*w,3*h,body)
        if h==2 then rect(l+1,t+5,2*w-2,1,edge or "8") end
    end
    middle(y+floor((h-1)/2),label,ink,body,x,x+w-1)
    if id then state.buttons[#state.buttons+1]={id=id,x=x,y=y,w=w,h=h} end
end
local function header()
    band(1,"b")
    rect(1,4,P,1,"8")
    rect(1+(state.frame*2)%max(1,P-6),4,6,1,"3")
    text(2,1,"CASINO","0","b")
    text(9,1,"/","3","b")
    text(11,1,"FLOPPY SLOTS","0","b")
    if not busy() and not locked() then
        button("info",W-8,1,9,1,state.info and "< BACK" or "PAYOUTS","a","4")
    end
end
local function celebrating()
    return state.win and state.reels[1]==BLACK and now()<state.celebrateUntil
end
local function jackpotHeader()
    local large=H>=23
    local jy=large and 3 or 2
    local paid=celebrating()
    local amount=paid and cash(state.prize) or poolText()
    if H<20 then
        middle(3,(paid and "PAID  " or "JACKPOT  ")..amount,"4")
        return 5
    end
    if paid then
        for i=1,16 do
            local x=(i*17+state.frame*2)%max(1,floor((P-30)/2))+1
            local y=(2*state.frame+i*7)%7+6
            dot(i%2==0 and x or P+1-x,y,i%3==0 and "0" or "4")
        end
    end
    if large then middle(jy,paid and "B L A C K   D I A M O N D" or "S H A R E D",paid and "0" or "3") end
    middle(jy+1,paid and "JACKPOT PAID" or (large and "J A C K P O T" or "PROGRESSIVE JACKPOT"),"4")
    if paid or connected() then moneyArt(3*(jy+1)+1,amount)
    else middle(jy+3,pool and "Connecting to host "..pool.host or "Restart to link jackpot","4") end
    return jy+5
end
local function drawReels(top,bottom)
    local y0,y1=top*3-2,bottom*3-1
    local cap=y1-y0>=20
    local innerEnd=cap and y1-5 or y1-1
    local cy=floor((y0+1+innerEnd+1)/2)
    local spacing=innerEnd-y0+2
    for i=1,3 do
        local x=floor((i-1)*W/3)*2+2
        local right=floor(i*W/3)*2-1
        local cx=floor((x+right+1)/2)
        local width=right-x+1
        local spin=state.spin
        local moving=spin and spin.tick<spin[i].stop
        local win=state.win and not spin
        local rim=win and (state.frame%6<3 and "4" or "0") or (moving and "9" or "8")
        local body="a"
        panel(x,y0,width,y1-y0+1,body,rim)
        for _,k in ipairs({x+1,right-4}) do
            rect(k,y0,4,1,"4")
            rect(k,y1,4,1,"1")
        end
        local trail=(state.frame+i*5)%(y1-y0-2)
        dot(x,y0+1+trail,"3")
        dot(right,y1-1-trail,"3")
        rect(x+1,y0+1,width-2,1,"7")
        local sweep=(state.frame+i*5)%(width+22)-11
        if not moving then
            for v=y0+2,innerEnd do
                local u=sweep-floor((v-y0)/2)
                if u>=1 and u<width-1 then dot(x+u,v,"8") end
            end
        end
        local function paint(id,offset)
            icon(id,cx,cy+offset,y0+1,innerEnd,width-3,spacing-4)
        end
        if moving then
            local reel=spin[i]
            local remaining=1-spin.tick/reel.stop
            local distance=floor((#reel-1)*spacing*(1-remaining^1.55))
            local index=1+floor(distance/spacing)
            local offset=distance%spacing
            paint(reel[index],offset)
            paint(reel[index+1],offset-spacing)
        else
            local id=state.reels[i]
            paint(id,0)
            if (id==4 or id==BLACK or win) and (state.frame+3*i)%16<6 then
                star(cx+min(6,floor(width/2)-3),cy-floor((spacing-4)/3),1,id==BLACK and "4" or "3")
            end
        end
        if cap then
            local caption=moving and "..." or SYMBOL[state.reels[i]]
            middle(bottom-1,caption:upper(),win and "4" or "2",body,ceil((x+2)/2),floor((right-1)/2))
        end
        for dy=-1,1 do
            if i==1 then rect(1,cy+dy,3-abs(dy),1,"4") end
            if i==3 then rect(P-2+abs(dy),cy+dy,3-abs(dy),1,"4") end
        end
    end
end

local changes={-5,0,15,30,50,100}
local labels={"-5","CLR","+15","+30","+50","+100"}
local function stakeKeys(y,h,compact)
    local cols=compact and 3 or 6
    for i=1,6 do
        local k=(i-1)%cols
        local x=floor(k*W/cols)+1
        local w=floor((k+1)*W/cols)+1-x
        local disabled=busy() or state.auto or (i>2 and state.bet>=min(state.balance or 0,MAX_BET))
        local color=disabled and "8" or (i==1 and "6" or (i==2 and "4" or "0"))
        button(not disabled and i or nil,x,y+floor((i-1)/cols)*h,w,h,labels[i],
            k%2==0 and "a" or "7",color,disabled and "a" or "8")
    end
end
local function actionKeys(y,h,compact)
    local w=floor(W*.60)
    local available=connected() and not busy() and not state.auto and state.balance>=state.bet
    local spinLabel=compact and "GO "..digits(state.bet) or "SPIN "..cash(state.bet)
    if busy() then
        spinLabel=compact and "BUSY" or (syncing() and "SYNCING" or state.spin and "SPINNING" or "BANK...")
    end
    button(available and "spin" or nil,1,y,w,h,spinLabel,available and "b" or "a",
        available and "0" or "2",available and "3" or "8")
    local enabled=state.auto
    local autoColor=enabled and (floor(state.frame/3)%2==0 and "5" or "d") or "a"
    local title=enabled and (compact and "STOP" or "AUTO ON") or (compact and "AUTO" or "AUTO OFF")
    button((enabled or available) and "auto" or nil,w+1,y,W-w,h,title,autoColor,
        autoColor=="5" and "f" or "0",enabled and "5" or "8")
end
local function message()
    if not connected() then return "Host offline" end
    if syncing() then return "Syncing pot..." end
    if state.status~="" then
        if #state.status>W and state.win then return "+"..cash(state.prize) end
        if #state.status>W and state.request then return "Bank pending" end
        return state.status
    end
    return state.auto and "Auto active" or "Choose your bet"
end
local function controls()
    local status=celebrating() and ("New jackpot  "..poolText()) or message()
    local n,t=remaining(state.limit)
    middle(H-7,status,state.win and "5" or "0")
    band(H-6,"a")
    local funds="Balance "..cash(state.balance)
    local count=limitText(false)
    if #funds+#count>W-3 then count=limitText(true) end
    if #funds+#count>W-3 then funds=cash(state.balance) end
    text(2,H-6,funds,"5","a")
    text(W-#count,H-6,count,(n<6 or t>0) and "4" or "3","a")
    if not busy() and (n==0 or not state.limit) then
        middle(H-4,t>0 and "Take a 15 minute break" or "Check floppy storage","2")
        middle(H-2,count,"4")
    else
        stakeKeys(H-5,3,false)
        actionKeys(H-2,3,false)
    end
end

local function keypad(compact)
    local padW=compact and W or min(W-6,27)
    local rowH=compact and max(1,min(2,floor((H-2)/4))) or min(3,floor((H-7)/4))
    local top=compact and H-4*rowH+1 or H-4*rowH-1
    local left=floor((W-padW)/2)+1
    local dots=string.rep("*",#state.pin)..string.rep("-",5-#state.pin)
    if compact then
        middle(1,dots.." "..limitText(true),"4")
        if top>2 then middle(2,state.status~="" and state.status or "Enter PIN","3") end
    else
        local dy=top-3
        middle(3,"CARD "..tostring(state.id)..(dy<6 and " / Enter PIN" or ""),"3")
        if dy>=8 then middle(4,"Jackpot  "..poolText(),"4") end
        if dy>=6 then middle(dy-2,"Enter your 5-digit PIN","0") end
        for i=1,5 do
            local x=floor((W-19)/2)+1+(i-1)*4
            local active=i==#state.pin+1
            button(nil,x,dy,3,3,i<=#state.pin and "*" or "",active and "b" or "7",
                "4",active and "3" or (i<=#state.pin and "4" or "8"))
        end
        middle(H,state.status~="" and state.status or limitText(false),state.status~="" and "4" or "2")
    end
    for i,key in ipairs({"1","2","3","4","5","6","7","8","9","CLR","0","OK"}) do
        local col=(i-1)%3
        local x=left+floor(col*padW/3)
        local w=left+floor((col+1)*padW/3)-x
        local y=top+floor((i-1)/3)*rowH
        button(not state.request and key or nil,x,y,w,rowH,key,
            key=="OK" and "b" or (i%2==0 and "7" or "a"),
            key=="CLR" and "6" or "0",key=="OK" and "3" or "8")
    end
end

local function payoutPage()
    middle(3,"THREE MATCHING SYMBOLS","4")
    local gap=H>=21 and 2 or 1
    for i=1,6 do
        local y=5+(i-1)*gap
        local bar=i%2==1 and "a" or "7"
        band(y,bar)
        text(3,y,i==BLACK and "Black diamond" or SYMBOL[i],"0",bar)
        local right=i==BLACK and "Jackpot" or FACTOR[i].."x bet"
        text(W-1-#right,y,right,i==BLACK and "4" or "3",bar)
    end
    middle(H-4,"Jackpot chance  0.01% per spin","4")
    middle(H-2,"Shared jackpot  "..poolText(),"2")
    middle(H-1,"250 spins / 15 min break","3")
end

local function compactHome()
    band(1,"b")
    middle(1,"POT "..poolText(),"4","b")
    middle(2,state.id and cash(state.balance) or "FLOPPY SLOTS","5")
    if H>=9 then
        local names={"CH","LE","BL","DI","77","BD"}
        local r=state.reels
        local function mark(i)
            if state.spin and state.spin.tick<state.spin[i].stop then
                return names[1+(i+state.spin.tick)%6]
            end
            return names[r[i]]
        end
        middle(3,mark(1).."  "..mark(2).."  "..mark(3),"4")
        middle(4,limitText(true),"3")
    end
    if not state.id then middle(H-2,"Insert card","4") return end
    local left=remaining(state.limit)
    middle(H-4,message(),state.win and "5" or "0")
    if not busy() and left==0 then middle(H-2,limitText(false),"4") return end
    stakeKeys(H-3,1,true)
    actionKeys(H-1,2,true)
end

local function draw()
    background()
    local compact=W<33 or H<16
    local pinPage=state.id and not state.balance and not state.spin and not (state.request and state.request.kind~="bal")
    local left,pause=remaining(state.limit)
    local center=floor(H/2)
    if W<12 or H<8 then
        middle(center,"Resize screen","4")
    elseif state.admin then
        middle(center-2,"Admin exit","4")
        middle(center,string.rep("*",#state.admin),"0")
        middle(center+2,"Enter / Tab","3")
    elseif locked() or (ledger.pending and not busy() and ledger.pending.phase=="due" and
            (ledger.pending.id~=state.id or state.balance)) then
        if not compact then header() end
        local due=ledger.pending.phase=="due"
        middle(center-2,due and "Prize pending" or "Bank check","4")
        middle(center,due and (compact and "Reinsert card" or "Reinsert the winning card") or "Call an admin","0")
        if not compact then middle(center+2,"Jackpot  "..poolText(),"3") end
    elseif syncing() and not state.balance then
        middle(center,"Syncing pot...","4")
        middle(center+2,poolText(),"3")
    elseif state.info and not compact then
        header()
        payoutPage()
    elseif pinPage then
        if not compact then header() end
        if (pause>0 or not state.limit) and not ledger.pending then
            middle(center-2,pause>0 and "Time to rest" or "Check floppy","4")
            middle(center,limitText(true),"0")
            if not compact then
                middle(center-4,"Jackpot  "..poolText(),"4")
                middle(center+2,pause>0 and "250 spins when the break ends" or "Insert a writable bank card","3")
            end
        else
            keypad(compact)
        end
    elseif compact then
        compactHome()
    else
        header()
        local top=jackpotHeader()
        drawReels(top,H-8)
        if state.id and state.balance then controls()
        elseif busy() then middle(H-5,"Completing round...","4")
        else
            middle(H-7,"3 black diamonds win the jackpot","2")
            local mid=floor((P+1)/2)
            for i=1,3 do
                local c=(state.frame+i)%6<2 and "4" or "8"
                rect(mid-5-i*2,(H-5)*3-1,i,1,c)
                rect(mid+6+i,(H-5)*3-1,i,1,c)
            end
            panel(mid-5,(H-5)*3-5,10,9,"b","3")
            rect(mid-3,(H-5)*3-4,5,3,"2")
            rect(mid,(H-5)*3-4,1,3,"7")
            rect(mid-3,(H-5)*3,6,3,"0")
            middle(H-2,state.drive and "INSERT YOUR FLOPPY CARD" or "CONNECT A DISK DRIVE","4")
            middle(H,"$5 - $2,000  /  250 spins","3")
        end
    end
    flush()
end

local sounds={
    {"harp",10,14,17}, {"pling",15,19,22}, {"bell",12,16,12},
    {"chime",12,19,23}, {"pling",12,16,19,24},
    {"bell",18,21,24,0,18,21,24,0,18,21,24},
    {"didgeridoo",9,7,5,3,1}
}
local function note(instrument,pitch)
    if not speaker then return end
    local ok,played=pcall(speaker.playNote,instrument,SOUND_VOLUME,pitch)
    if not ok or played==false then pcall(speaker.playNote,"harp",SOUND_VOLUME,pitch) end
end
local function playSound(index)
    if not speaker then return end
    state.notes=sounds[index]
    state.noteIndex=2
    state.nextNote=now()
    if index==7 then note("basedrum",6) end
end
local function soundTick()
    if state.notes and now()>=state.nextNote then
        local pitch=state.notes[state.noteIndex]
        if not pitch then state.notes=nil return end
        if pitch>0 then note(state.notes[1],pitch) end
        state.noteIndex=state.noteIndex+1
        state.nextNote=now()+160
    end
end

local function sendResults()
    for i=1,min(6,#ledger.outbox) do
        if LEADERBOARD_ID then pcall(rednet.send,LEADERBOARD_ID,ledger.outbox[i],LB)
        else pcall(rednet.broadcast,ledger.outbox[i],LB) end
    end
end
local function acknowledged(sender,id)
    if LEADERBOARD_ID and sender~=LEADERBOARD_ID then return end
    for i,event in ipairs(ledger.outbox) do
        if event.id==id then table.remove(ledger.outbox,i) save() return end
    end
end
local function bankError()
    local q=state.request
    state.request=nil
    stopAuto()
    if q.kind=="bal" then
        if q.session==state.session then state.status="Bank offline" state.pin="" end
    else
        print("Bank confirmation missing. Check the log, then run with --recover.")
    end
end
local function request(kind,id,pin,amount,session)
    assert(not state.request,"Previous bank request is still open")
    local msg=kind=="bal" and {kind,id,ATM_NAME,pin} or {kind,id,amount,ATM_NAME,pin}
    state.request={kind=kind,id=id,session=session,deadline=now()+8000}
    local ok,sent=pcall(rednet.send,BANK_SERVER_ID,msg,BANK_PROTOCOL)
    if not ok or sent==false then bankError() end
end
local function pay(pin,session)
    local r=ledger.pending
    assert(r.phase=="due" and r.prize>0)
    r.phase="credit"
    save()
    state.status="Crediting "..cash(r.prize)
    request("dep",r.id,pin,r.prize,session)
end

local function betLimit()
    return min(MAX_BET,floor((state.balance or 0)/BASE_BET)*BASE_BET)
end
local function startSpin()
    if busy() or ledger.pending or state.admin or state.info then return end
    local session=state.session
    pollDisk()
    if session~=state.session or not state.id or not state.balance or #state.pin~=5 then stopAuto() return end
    local bet=state.bet
    if bet<BASE_BET or bet>betLimit() or bet%BASE_BET~=0 then
        state.status="Insufficient balance" stopAuto() return
    end
    if not connected() then stopAuto() return end
    if not integer(shared.total+bet) then state.status="Jackpot storage full" stopAuto() return end
    if not rednet.isOpen(modem) then state.status="Bank offline" stopAuto() return end
    local ok,limit=pcall(loadLimit,state.path)
    if not ok then state.limit=nil state.status="Check floppy storage" stopAuto() return end
    state.limit=limit
    local left=remaining(limit)
    if left<=0 then stopAuto() return end
    local reels={roll(1),roll(2),roll(3)}
    local r={id=state.id, name=state.name, time=now(), phase="charge", bet=bet,
        reels=reels, serial=pool.serial+1, prize=0}
    -- Reserve on the card before contacting the bank so changing machines cannot
    -- bypass a spin. An explicit decline restores the counter if still mounted.
    local reserved={count=SPIN_LIMIT-left+1,deadline=left==1 and now()+COOLDOWN_MS or 0}
    if not pcall(writeLimit,reserved) then
        state.limit=nil state.status="Cannot write floppy" stopAuto() return
    end
    if left==1 then stopAuto() end
    state.oldLimit=limit
    ledger.pending=r
    save()
    state.nextSpin,state.win,state.roundPin=nil,nil,state.pin
    state.status="Charging "..cash(bet)
    request("wit",r.id,state.roundPin,bet,session)
end

local function finishRound(session,newBalance)
    local r=ledger.pending
    settle(newBalance)
    state.roundPin=nil
    sendResults()
    local jackpot=r.prize>0 and r.reels[1]==BLACK
    playSound(r.prize>0 and r.reels[1] or 7)
    if not session or state.session~=session then
        state.reels={1,BLACK,5}
        state.status=""
        state.win=nil
        stopAuto()
        return
    end
    state.reels=r.reels
    state.balance=newBalance
    state.win,state.prize=r.prize>0,r.prize
    state.status=jackpot and "JACKPOT  +"..cash(r.prize)
        or (state.win and "Won "..cash(r.prize) or "No match")
    state.celebrateUntil=jackpot and now()+3000 or 0
    if not state.auto then return end
    local left=remaining(state.limit)
    if left==0 or betLimit()<r.bet then stopAuto()
    else state.nextSpin=now()+(jackpot and 3800 or 1100) end
end

local function startReels(session,newBalance)
    state.spin={tick=0,session=session,balance=newBalance}
    for i=1,3 do
        local strip={state.reels[i]}
        strip.stop=19+6*i
        for n=1,3+i do strip[#strip+1]=roll(i) end
        strip[#strip+1]=ledger.pending.reels[i]
        state.spin[i]=strip
    end
    state.status="Reels spinning..."
    state.notes=nil
    note("pling",20)
end
local function advance()
    local s=state.spin
    s.tick=s.tick+1
    for i=1,3 do
        if s.tick==s[i].stop then
            state.reels[i]=ledger.pending.reels[i]
            note("harp",7+3*i)
        end
    end
    if s.tick>=s[3].stop then
        state.spin=nil
        if ledger.pending.prize>0 then pay(state.roundPin,s.session)
        else finishRound(s.session,s.balance) end
    end
end

local function poolReply(sender,m)
    if not pool or sender~=pool.host or type(m)~="table" or m.key~=pool.key
        or type(m.epoch)~="string" or (pool.epoch and m.epoch~=pool.epoch)
        or not integer(m.revision) or m.revision<shared.revision
        or not integer(m.total) or not integer(m.serial) or m.serial<pool.serial then return end
    local r=ledger.pending
    if m.serial>pool.serial and not (r and r.phase=="sync" and m.serial==r.serial) then return end
    if not pool.epoch then
        if m.serial~=0 then return end
        pool.epoch,ledger.pot=m.epoch,0
        save()
    end
    shared.total,shared.revision,shared.expires=m.total,m.revision,now()+6000
    if not syncing() or m.serial~=r.serial or m.bet~=r.bet or not integer(m.award) then return end
    if r.phase=="sync" then
        if m.paid or (blackTriple(r) and m.award<r.bet) or (not blackTriple(r) and m.award~=0) then return end
        r.prize=outcome(r.reels,r.bet,m.award)
        r.phase,pool.serial="due",r.serial
        save()
        local resume=state.resume
        state.resume=nil
        if resume then startReels(resume.session,resume.balance)
        elseif r.prize==0 then settle() end
        -- After a restart a prize waits for the original card and PIN.
    elseif m.paid and m.award==r.prize then
        finishRound(state.paidSession,r.newBalance)
        state.paidSession=nil
    end
end

local function bankReply(sender,msg)
    local q=state.request
    if not q or sender~=BANK_SERVER_ID or type(msg)~="table"
        or msg[1]~=q.kind.."R" or type(msg[2])~="boolean" then return end
    local balance=tonumber(msg[3])
    if msg[2] and (not balance or not (balance>=0 and balance<2^53)) then bankError() return end
    state.request=nil
    local same=q.session==state.session and q.id==state.id
    if q.kind=="bal" then
        if not same then return end
        if not msg[2] then
            state.pin,state.status="","PIN rejected"
        else
            state.balance=balance
            state.status="Choose your bet"
            if ledger.pending and ledger.pending.phase=="due" and ledger.pending.id==q.id then
                state.reels=ledger.pending.reels
                pay(state.pin,q.session)
            end
        end
    elseif q.kind=="wit" then
        if msg[2] then
            if same then state.balance=balance end
            funded()
            state.resume={session=q.session,balance=balance}
            shared.nextSend=0
            syncPool()
        else
            stopAuto()
            if same then
                if not pcall(writeLimit,state.oldLimit) then state.limit=nil end
                state.status="Bet declined"
            end
            state.roundPin,ledger.pending=nil,nil
            save()
        end
        state.oldLimit=nil
    elseif q.kind=="dep" then
        if msg[2] then
            if recordCredit(balance) then
                state.paidSession=q.session
                if same then state.balance=balance end
                shared.nextSend=0
                syncPool()
            else finishRound(q.session,balance) end
        else
            stopAuto()
            ledger.pending.phase="due"
            state.roundPin=nil
            save()
            print("Prize declined. Reinsert the winning card and enter its PIN to collect.")
        end
    end
end
local function press(id)
    if state.admin or locked() then return end
    if id=="auto" and state.auto then stopAuto() return end
    if busy() then return end
    if id=="info" then stopAuto() state.info=not state.info return end
    if not state.id or state.info then return end
    if not state.balance then
        if id=="CLR" then state.pin="" state.status=""
        elseif id=="OK" then
            if #state.pin~=5 then state.status="Enter 5 digits" return end
            state.status="Checking PIN..."
            request("bal",state.id,state.pin,nil,state.session)
        elseif type(id)=="string" and id:match("^%d$") and #state.pin<5 then
            state.pin=state.pin..id
            state.status=""
        end
        return
    end
    if ledger.pending or state.auto or remaining(state.limit)==0 then return end
    if type(id)=="number" then
        local delta=changes[id]
        state.bet=delta==0 and BASE_BET or max(BASE_BET,min(betLimit(),state.bet+delta))
        state.status=state.bet==MAX_BET and "Maximum bet" or "Bet "..cash(state.bet)
        state.win=nil
    elseif id=="spin" or id=="auto" then
        state.auto=id=="auto"
        startSpin()
    end
end
local function touch(x,y)
    for _,b in ipairs(state.buttons) do
        if x>=b.x and x<b.x+b.w and y>=b.y and y<b.y+b.h then
            press(b.id)
            return
        end
    end
end

local function run()
    resize()
    pollDisk()
    -- Restore all displays immediately if the host rebooted mid-broadcast.
    if book then
        applyJackpotBonus()
        publishAll()
    end
    syncPool()
    draw()
    local tick=os.startTimer(.15)
    local nextPoll,nextSend=0,0
    local ctrl=false
    while true do
        local ev,a,b,c=os.pullEventRaw()
        local repaint=false
        if ev=="terminate" or (ev=="key" and ctrl and a==keys.r) then
            ctrl=false
            stopAuto()
            if not busy() then state.admin="" end
            repaint=true
        elseif ev=="key" and (a==keys.leftCtrl or a==keys.rightCtrl) then ctrl=true
        elseif ev=="key_up" and (a==keys.leftCtrl or a==keys.rightCtrl) then ctrl=false
        elseif state.admin and (ev=="key" or ev=="char") then
            if ev=="char" and #state.admin<40 then state.admin=state.admin..a
            elseif a==keys.tab then state.admin=nil
            elseif a==keys.backspace then state.admin=state.admin:sub(1,-2)
            elseif a==keys.enter then
                if state.admin==EXIT_PASSWORD then return end
                state.admin=nil
            end
            repaint=true
        elseif ev=="timer" and a==tick then
            state.frame=state.frame+1
            if now()>=nextPoll then pollDisk() nextPoll=now()+350 end
            if not connected() then stopAuto() end
            syncPool()
            if state.request and now()>=state.request.deadline then bankError() end
            if state.spin then advance()
            elseif state.auto and state.nextSpin and now()>=state.nextSpin then startSpin() end
            soundTick()
            if now()>=nextSend then sendResults() nextSend=now()+3000 end
            tick=os.startTimer(state.spin and .08 or .15)
            repaint=true
        elseif ev=="monitor_touch" and a==monitorName and not state.admin then
            local session=state.session
            pollDisk()
            if session==state.session then touch(b,c) end
            repaint=true
        elseif ev=="rednet_message" then
            if c==BANK_PROTOCOL then bankReply(a,b) repaint=true
            elseif c==POOL_IN then handlePool(a,b)
            elseif c==POOL_OUT then poolReply(a,b) repaint=true
            elseif c==ACK then acknowledged(a,b) end
        elseif ev=="monitor_resize" and a==monitorName then
            stopAuto()
            state.info=false
            resize()
            repaint=true
        elseif ev=="disk" or ev=="disk_eject" or ev=="peripheral" or ev=="peripheral_detach" then
            if ev=="peripheral" and a==modem and peripheral.getType(a)=="modem" then
                rednet.open(modem)
                shared.nextSend=0
                syncPool()
            elseif ev=="peripheral_detach" and a==modem then
                shared.expires=0
                stopAuto()
            end
            if ev=="disk_eject" and a==state.drive then changeDisk(nil,state.drive,nil) end
            pollDisk()
            repaint=true
        end
        if repaint then draw() end
    end
end

local ok,err=pcall(run)
if not ok then
    pcall(function()
        mon.setBackgroundColor(colors.black)
        mon.clear()
        mon.setCursorPos(1,1)
        mon.setTextColor(colors.white)
        mon.write("Please call an admin")
    end)
    error(err,0)
end
mon.setBackgroundColor(colors.black)
mon.clear()
mon.setCursorPos(1,1)
