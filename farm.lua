-- ================ SERVICES & COMMONS ================
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local VirtualUser = game:GetService("VirtualUser") -- Anti-AFK fallback

local LocalPlayer = Players.LocalPlayer
local WORLD_CHARACTERS = workspace:WaitForChild("World"):WaitForChild("Characters")
local NPC_ASSETS = ReplicatedStorage:WaitForChild("Assets"):WaitForChild("NPCs")

-- Networking used by autofarm
local GlobalEvents = ReplicatedStorage:WaitForChild("@rbxts/wcs:source/networking@GlobalEvents")
local SkillRemote = GlobalEvents:WaitForChild("requestSkill")
local EquipRemote = ReplicatedStorage:WaitForChild("Services"):WaitForChild("InventoryService"):WaitForChild("RF"):WaitForChild("EquipTool")

-- Networking used by refine
local MinigameService = ReplicatedStorage:WaitForChild("Services"):WaitForChild("MinigameService")
local InventoryService = ReplicatedStorage:WaitForChild("Services"):WaitForChild("InventoryService")
local startRE = MinigameService.RE.MinigameStarted
local finishRF = MinigameService.RF.FinishMinigame
local equipRF = InventoryService.RF.EquipTool
local activateRF = InventoryService.RF.ActivateTool



-- ================ ANTI-AFK LOGIC (AUTOMATIC) ================
task.spawn(function()
    if getconnections then
        for _, connection in pairs(getconnections(LocalPlayer.Idled)) do
            if connection["Disable"] then
                connection["Disable"](connection)
            elseif connection["Disconnect"] then
                connection["Disconnect"](connection)
            end
        end
    else
        LocalPlayer.Idled:Connect(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new())
        end)
    end
end)



-- ================ AUTOFARM SETTINGS ================
local Settings = {
    Farming = false,
    SelectedFolders = {},
    MobPriorities = {},
    PriorityUIElements = {},
    PositionMode = "Above",
    Distance = 7,
    TweenSpeed = 180,

    -- Dodge Settings (Optimized defaults)
    DodgeDistance = 80,
    DodgeDuration = 1.2,
    DodgeCooldown = 1.5,

    Target = nil,
    IsGripping = false,
    IsDodging = false,
    DodgeEndTime = 0,
    LastDodgeFinish = 0,
    LastGripTime = 0,
    LastEquipAttempt = 0,

    -- FLICKER PATCH STATE
    CurrentState = "IDLE", -- IDLE, TRANSIT, COMBAT

    -- Unload flag
    Unloaded = false,
}

-- Render distance threshold: only switch to COMBAT when within this distance of the mob
local RENDER_THRESHOLD = 1000

local FolderMap = {
    ["Bandit"]   = CFrame.new(-3879.6, 31.6, 3106.1),
    ["Dwarf"]    = CFrame.new(-3031.5, 69.2, 6266.5),
    ["Dryad"]    = CFrame.new(-5906.2, 56.2, 6600.1),
    ["Treeling"] = CFrame.new(-5906.2, 56.2, 6600.1),
    ["Jinmok"]   = CFrame.new(-4255.852, 50.281, 6969.335),
    ["Giant"]   = CFrame.new(-2808.800048828125, 18, 3521.5),
    ["Huo Tian"] = CFrame.new(-3933.489990234375, 401.5315246582031, 2505.840576171875),
    ["Qin Chen"] = CFrame.new(-2187.800048828125, 15.219380378723145, 5149.2001953125),
    ["Liu Mei"]  = CFrame.new(-2187.800048828125, 15.219380378723145, 5149.2001953125),
    ["Luo Wuji"]  = CFrame.new(-5904.02978515625, 148.95217895507812, 4058.850341796875),
}

-- ================ CHARACTER RESET ON DEATH ================
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local LocalPlayer = Players.LocalPlayer
local WORLD_CHARACTERS = workspace:WaitForChild("World"):WaitForChild("Characters")

-- Target the RemoteFunction
local ResetRemote = ReplicatedStorage
    :WaitForChild("Services")
    :WaitForChild("CombatService")
    :WaitForChild("RF")
    :WaitForChild("ResetPlayer")

local function attachHealthMonitor(character)
    local humanoid = character:WaitForChild("Humanoid", 10)
    if not humanoid then return end

    -- Detects when the standard Health property changes
    humanoid:GetPropertyChangedSignal("Health"):Connect(function()
        -- Condition: Health hits 0 AND the script isn't toggled off
        if humanoid.Health <= 0 and (not Settings or not Settings.Unloaded) then
            pcall(function()
                ResetRemote:InvokeServer()
            end)
        end
    end)
end

-- 1. Initial Setup: Find current character in the World folder
local initialChar = WORLD_CHARACTERS:FindFirstChild(LocalPlayer.Name)
if initialChar then
    attachHealthMonitor(initialChar)
end

-- 2. Persistence: Watch for your name appearing in the World folder after respawning
WORLD_CHARACTERS.ChildAdded:Connect(function(child)
    if child.Name == LocalPlayer.Name then
        attachHealthMonitor(child)
    end
end)
-- ================ AUTOFARM UTILITIES ================
local lastSkillTick = 0
local SKILL_COOLDOWN = 0.03 -- small debounce to avoid bursts

local function castSkill(name, state)
    if not name then return end
    if not Settings.Farming or Settings.Unloaded then return end
    if tick() - lastSkillTick < SKILL_COOLDOWN then return end
    lastSkillTick = tick()
    local ok, buffer = pcall(function() return buffer end)
    -- Defensive: if buffer/fromstring isn't available, avoid error
    local raw = string.char(#name) .. "\000\000\000" .. name .. string.char(state or 1) .. "\000\000\000\000"
    pcall(function()
        if ok and buffer and buffer.fromstring then
            SkillRemote:FireServer({ buffer = buffer.fromstring(raw), blobs = {} })
        else
            SkillRemote:FireServer({ buffer = raw, blobs = {} })
        end
    end)
end

local function checkWeapon()
    if not Settings.Farming or Settings.Unloaded then return end
    local char = LocalPlayer.Character
    if char and not char:FindFirstChildOfClass("Tool") then
        if tick() - Settings.LastEquipAttempt > 1.5 then
            Settings.LastEquipAttempt = tick()
            pcall(function() EquipRemote:InvokeServer("Combat") end)
        end
    end
end

local function isMobInFolder(mobName, folderName)
    local folder = NPC_ASSETS:FindFirstChild(folderName)
    return folder and folder:FindFirstChild(mobName) ~= nil
end

local function getTarget()
    if Settings.Unloaded then return nil end
    local potential = {}
    for _, mob in pairs(WORLD_CHARACTERS:GetChildren()) do
        local hum = mob:FindFirstChild("Humanoid")
        if not hum or mob:FindFirstChild("Death") then continue end
        for _, folder in pairs(Settings.SelectedFolders) do
            if isMobInFolder(mob.Name, folder) then
                table.insert(potential, {Instance = mob, Priority = Settings.MobPriorities[folder] or 1, Folder = folder})
            end
        end
    end

    -- Prefer non-Clementine Dryads if present
    for _, t in pairs(potential) do
        local h = t.Instance:FindFirstChild("Humanoid")
        if t.Folder == "Dryad" and t.Instance.Name ~= "Clementine" and h and h.Health > 0 then
            return t.Instance
        end
    end

    table.sort(potential, function(a, b) return a.Priority > b.Priority end)
    return potential[1] and potential[1].Instance or nil
end

-- ================ DOWNED & GRIP ================
local soundTypes = { Impact = true, FistSwing = true, Slash = true }
local soundTimeouts = {}

local function isMobGripped(mob)
    for _, desc in ipairs(mob:GetDescendants()) do
        if desc:IsA("Sound") and desc.Name == "Gripped" then
            -- Prefer checking Playing so transient/created-but-not-playing sounds don't count
            local ok, playing = pcall(function() return desc.Playing end)
            if ok and playing then
                return true
            end
            -- fallback: if Playing not available, treat presence as grip
            if not ok then
                return true
            end
        end
    end
    return false
end


local function isMobDowned(mob)
    if not mob then return false end
    local hum = mob:FindFirstChild("Humanoid")
    local root = mob:FindFirstChild("HumanoidRootPart")
    if not hum or not root then return false end

    if hum.Health <= 0 then return true end

    for _, desc in ipairs(mob:GetDescendants()) do
        if desc.Name == "RagdollColisionPart" then
            return true
        end
    end

    if hum.Health > hum.MaxHealth * 0.1 then return false end

    local now = tick()
    local lastSoundTick = soundTimeouts[mob] or now
    soundTimeouts[mob] = lastSoundTick

    for _, desc in ipairs(root:GetDescendants()) do
        if desc:IsA("Sound") and soundTypes[desc.Name] then
            soundTimeouts[mob] = now
            break
        end
    end

    return (now - soundTimeouts[mob]) > 10
end

-- ================ TWEEN MANAGEMENT (PATCHED) ================
local activeTween = nil

local function stopTween()
    if activeTween then
        if activeTween.conn then
            pcall(function() activeTween.conn:Disconnect() end)
            activeTween.conn = nil
        end
        activeTween = nil
    end
    local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if root then
        pcall(function() root.Anchored = false end)
    end
end

local function moveTo(coord)
    if Settings.Unloaded then return end
    local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if not root or not coord or Settings.CurrentState == "TRANSIT" then return end

    Settings.CurrentState = "TRANSIT"
    stopTween()

    local startPos = root.Position
    local targetPos = (typeof(coord) == "CFrame" and coord.Position) or (coord.Position and coord.Position) or coord
    if not targetPos then
        Settings.CurrentState = "IDLE"
        return
    end

    local dist = (startPos - targetPos).Magnitude

    if dist < 15 then
        Settings.CurrentState = "IDLE"
        return
    end

    local duration = math.clamp(dist / Settings.TweenSpeed, 0.2, 8)
    local startCFrame = root.CFrame
    local goalCFrame = CFrame.lookAt(targetPos, targetPos + startCFrame.LookVector)

    activeTween = {
        conn = nil,
        startTick = tick(),
        duration = duration,
        start = startCFrame,
        goal = goalCFrame
    }

    activeTween.conn = RunService.RenderStepped:Connect(function()
        if Settings.Unloaded or not activeTween or not Settings.Farming then
            stopTween()
            Settings.CurrentState = "IDLE"
            return
        end

        -- Only switch to COMBAT if the target is actually close enough to render/engage.
        local currentTarget = getTarget and getTarget()
        if currentTarget then
            local tPart = currentTarget:FindFirstChild("HumanoidRootPart") or currentTarget:FindFirstChild("Head")
            if tPart then
                local distToTarget = (root.Position - tPart.Position).Magnitude
                if distToTarget <= RENDER_THRESHOLD then
                    stopTween()
                    Settings.CurrentState = "COMBAT"
                    return
                end
            end
        end

        local alpha = math.clamp((tick() - activeTween.startTick) / activeTween.duration, 0, 1)
        pcall(function()
            root.CFrame = activeTween.start:Lerp(activeTween.goal, alpha)
            root.Velocity = Vector3.zero
        end)

        if alpha >= 1 then
            stopTween()
            Settings.CurrentState = "IDLE"
        end
    end)
end

-- ================ PRIORITY ROTATION & SPAWN FALLBACK ================
local spawnVisitedTick, spawnDeadUntil = {}, {}
local SPAWN_WAIT, DEAD_COOLDOWN = 8, 25
local rotationIndex, sortedFolders = 1, {}

local function refreshSortedFolders()
    sortedFolders = {}
    for _, folder in pairs(Settings.SelectedFolders) do
        if folder ~= "Giant" and folder ~= "Assassin" then -- exclude Giant and Assassin from the general rotation
            table.insert(sortedFolders, folder)
        end
    end
    table.sort(sortedFolders, function(a, b)
        local pa, pb = Settings.MobPriorities[a] or 1, Settings.MobPriorities[b] or 1
        if pa == pb then return a < b end
        return pa > pb
    end)
    rotationIndex = 1
end

local function nextFolder()
    if #sortedFolders == 0 then return nil end
    rotationIndex = rotationIndex % #sortedFolders + 1
    return sortedFolders[rotationIndex]
end

local function getCurrentFolder()
    if #sortedFolders == 0 then return nil end
    return sortedFolders[rotationIndex]
end

local function shouldSkipFolder(folder)
    local untilTick = spawnDeadUntil[folder]
    return untilTick and tick() < untilTick
end

local function atSpawn(rootPos, coord)
    return (rootPos - coord.Position).Magnitude <= 15
end

-- ================ COMBAT LOOP (FIXED: AVOID CANCELING GRIP ANIMATION USING GripWeld CHECK) ================
task.spawn(function()
    -- persistent tables to ensure we only send packets once per mob instance
    local stopAttackSentFor = {}
    local gripSentFor = {}            -- per-mob debounce for Grip packets (set AFTER we send a Grip)
    local localGripInProgress = {}    -- per-mob local animation guard (prevents immediate re-cast that cancels animation)
    local LOCAL_GRIP_BLOCK = 1.4      -- seconds to locally block re-cast after we send Grip

    -- Helper: check whether the local player's HumanoidRootPart currently has a GripWeld
    local function localPlayerHasGripWeld()
        local ok, result = pcall(function()
            local char = LocalPlayer.Character
            if not char then return false end
            local hrp = char:FindFirstChild("HumanoidRootPart")
            if not hrp then return false end
            -- direct child named GripWeld or any descendant named GripWeld
            if hrp:FindFirstChild("GripWeld") then return true end
            for _, d in ipairs(hrp:GetDescendants()) do
                if d.Name == "GripWeld" then
                    return true
                end
            end
            return false
        end)
        return ok and result or false
    end

    while true do
        task.wait(0.1)
        if Settings.Unloaded then break end

        if not Settings.Farming then
            -- ensure no lingering target or actions
            Settings.Target = nil
            Settings.IsDodging = false
            Settings.IsGripping = false
            stopTween()
            Settings.CurrentState = "IDLE"
            continue
        end

        if Settings.Farming and Settings.Target then
            local mob = Settings.Target
            if not mob then
                Settings.Target = nil
                continue
            end

            local hum = mob:FindFirstChild("Humanoid")
            local tPart = mob:FindFirstChild("HumanoidRootPart")
            if not hum or not tPart then
                Settings.Target = nil
                continue
            end

            -- Early detection: determine whether we should skip attacking
            local grippedEarly = isMobGripped(mob)
            local downedEarly = isMobDowned(mob)
            local skipAttacks = grippedEarly or downedEarly
            -- Preserve gripped/downed detection for other systems
            Settings.IsGripping = grippedEarly or downedEarly

            -- Dodge Logic (still runs even if skipAttacks is true)
            local canDodge = (tick() - Settings.LastDodgeFinish) > Settings.DodgeCooldown
            if not Settings.IsDodging and canDodge then
                for _, desc in ipairs(mob:GetDescendants()) do
                    if (desc:IsA("Sound") and desc.Name == "DeadlyWarning") or desc.Name == "Fire" then
                        Settings.IsDodging = true
                        Settings.DodgeEndTime = tick() + Settings.DodgeDuration
                        break
                    end
                end
            end
            if Settings.IsDodging and tick() > Settings.DodgeEndTime then
                Settings.IsDodging = false
                Settings.LastDodgeFinish = tick()
            end

            -- Re-evaluate definitive downed state for grip handling
            local isDowned = isMobDowned(mob)
            -- Keep Settings.IsGripping true while gripped or downed
            Settings.IsGripping = Settings.IsGripping or isDowned

            -- Send a single "stop attack" LightAttack packet once when the mob first becomes downed
            if isDowned and not stopAttackSentFor[mob] then
                stopAttackSentFor[mob] = true
                local ok, buf = pcall(function() return buffer end)
                local payload
                if ok and buf and buf.fromstring then
                    payload = { buffer = buf.fromstring("\v\000\000\000LightAttack\000\000\000\000\000"), blobs = {} }
                else
                    payload = { buffer = "\v\000\000\000LightAttack\000\000\000\000\000", blobs = {} }
                end
                pcall(function() SkillRemote:FireServer(payload) end)
            end

            -- cleanup so the same mob can be handled again if it revives or is removed
            if (not isDowned) and stopAttackSentFor[mob] then
                stopAttackSentFor[mob] = nil
            end
            if mob and mob:FindFirstChild("Death") and stopAttackSentFor[mob] then
                stopAttackSentFor[mob] = nil
            end

            local myRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")

            -- ===== REPLACED isDowned handling with GripWeld check and local-cast guard =====
            if isDowned then
                if myRoot then
                    local dist = (myRoot.Position - tPart.Position).Magnitude

                    -- Ensure we mark gripping state
                    Settings.IsGripping = true

                    -- Helper: treat presence of a "Gripped" Sound under HumanoidRootPart as authoritative
                    local function serverShowsGripped(m)
                        if not m then return false end
                        local rootPart = m:FindFirstChild("HumanoidRootPart") or m:FindFirstChild("Head")
                        if rootPart then
                            for _, desc in ipairs(rootPart:GetDescendants()) do
                                if desc:IsA("Sound") and desc.Name == "Gripped" then
                                    return true
                                end
                            end
                        end
                        -- fallback: search whole model (rare)
                        for _, desc in ipairs(m:GetDescendants()) do
                            if desc:IsA("Sound") and desc.Name == "Gripped" then
                                return true
                            end
                        end
                        return false
                    end

                    -- If we are within 5 studs, attempt GRIP but only if server hasn't already indicated it
                    if dist <= 5 then
                        local serverHasGrip = serverShowsGripped(mob)
                        local localHasGripWeld = localPlayerHasGripWeld()

                        -- If server no longer shows grip, allow future Grip attempts (clear per-mob flags)
                        if not serverHasGrip and gripSentFor[mob] then
                            gripSentFor[mob] = nil
                        end

                        -- Clear local in-progress guard if it expired
                        if localGripInProgress[mob] and (tick() - localGripInProgress[mob] > LOCAL_GRIP_BLOCK) then
                            localGripInProgress[mob] = nil
                        end

                        -- If the local player's HRP has a GripWeld, that means the local grip animation/process is active.
                        -- In that case we must NOT send another Grip packet because it will cancel the animation.
                        if localHasGripWeld then
                            -- ensure we mark local guard so we don't try to cast while weld exists
                            localGripInProgress[mob] = localGripInProgress[mob] or tick()
                            -- also mark gripSentFor so other logic doesn't attempt to re-send
                            gripSentFor[mob] = true
                        elseif serverHasGrip then
                            -- server already has grip; ensure we don't try again
                            gripSentFor[mob] = true
                        elseif gripSentFor[mob] then
                            -- we already sent a Grip earlier; wait for server to show it or for it to clear
                        elseif localGripInProgress[mob] then
                            -- we recently sent a local Grip; avoid re-casting which cancels animation
                        else
                            -- final safety: respect global LastGripTime debounce
                            if (tick() - Settings.LastGripTime > 1.2) then
                                -- send Grip and set local guard AFTER sending to avoid immediate re-cast
                                Settings.LastGripTime = tick()
                                pcall(function() castSkill("Grip", 1) end)
                                task.wait(0.05)
                                pcall(function() castSkill("Grip", 0) end)
                                -- mark that we sent a Grip for this mob and start a short local block
                                gripSentFor[mob] = true
                                localGripInProgress[mob] = tick()
                            end
                        end
                    end
                    -- If dist > 5, movement loop will TP us closer automatically.
                end
            else
                -- Not downed: clear gripping state and allow normal attacks
                Settings.IsGripping = false
                if not skipAttacks then
                    castSkill("LightAttack", 1)
                    task.wait(0.02)
                    castSkill("LightAttack", 0)
                end

                -- Clear per-mob grip debounce and local guard if mob revived or died
                if gripSentFor[mob] then
                    gripSentFor[mob] = nil
                end
                if localGripInProgress[mob] then
                    localGripInProgress[mob] = nil
                end
            end
            -- ===== end replaced block =====

            -- rest of your loop continues unchanged...
        end
    end
end)



-- ================ MOVEMENT LOOP ================
local hbConn
hbConn = RunService.Heartbeat:Connect(function()
    if Settings.Unloaded then
        if hbConn and hbConn.Connected then
            pcall(function() hbConn:Disconnect() end)
            hbConn = nil
        end
        stopTween()
        Settings.CurrentState = "IDLE"
        Settings.Target = nil
        return
    end

    if not Settings.Farming then
        stopTween()
        Settings.CurrentState = "IDLE"
        Settings.Target = nil
        return
    end

    checkWeapon()

    local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if not root then return end

    if #sortedFolders ~= #Settings.SelectedFolders then refreshSortedFolders() end

    local target = getTarget()
    Settings.Target = target

    -- AUTHORITY CHECK: if currently transiting, let the tween run
    if Settings.CurrentState == "TRANSIT" then return end

    if not target then
        Settings.CurrentState = "IDLE"
        if #sortedFolders >= 2 then
            local current = getCurrentFolder()
            if not current or shouldSkipFolder(current) then
                current = nextFolder()
            end
            if not current then return end

            local coord = FolderMap[current]
            if not coord then
                spawnDeadUntil[current] = tick() + DEAD_COOLDOWN
                current = nextFolder()
                coord = current and FolderMap[current]
                if not coord then return end
            end

            local rootPos = root.Position
            if not atSpawn(rootPos, coord) then
                moveTo(coord)
                spawnVisitedTick[current] = tick()
            else
                local arrivedAt = spawnVisitedTick[current] or tick()
                if tick() - arrivedAt > SPAWN_WAIT then
                    spawnDeadUntil[current] = tick() + DEAD_COOLDOWN
                    spawnVisitedTick[current] = nil
                    current = nextFolder()
                    local nextCoord = current and FolderMap[current]
                    if nextCoord then
                        moveTo(nextCoord)
                        spawnVisitedTick[current] = tick()
                    end
                end
            end
        else
            for _, folder in pairs(Settings.SelectedFolders) do
                local coord = FolderMap[folder]
                if coord then
                    local dist = (root.Position - coord.Position).Magnitude
                    if dist > 15 and not activeTween then
                        moveTo(coord)
                    end
                    break
                end
            end
        end
    else
        -- If we already have a target, decide whether to teleport to it first or enter combat.
        local tPart = target:FindFirstChild("HumanoidRootPart") or target:FindFirstChild("Head")
        local canEngage = false
        if tPart then
            local distToTarget = (root.Position - tPart.Position).Magnitude
            if distToTarget <= RENDER_THRESHOLD then
                canEngage = true
            else
                -- Target exists but is too far to render; teleport to the mob's position first.
                moveTo(CFrame.new(tPart.Position))
                -- Clear spawn visit tracking so we don't treat spawns as visited while moving to target.
                for _, folder in pairs(sortedFolders) do spawnVisitedTick[folder] = nil end
                return
            end
        else
            -- No part available (not rendered). Try to teleport to the folder spawn coordinate if known.
            local folderName = nil
            for _, f in pairs(Settings.SelectedFolders) do
                if isMobInFolder(target.Name, f) then folderName = f break end
            end
            local coord = folderName and FolderMap[folderName]
            if coord then
                moveTo(coord)
                for _, folder in pairs(sortedFolders) do spawnVisitedTick[folder] = nil end
                return
            else
                -- No coordinate known; do not prematurely enter combat. Try to idle and wait for render.
                return
            end
        end

       if canEngage then
            -- We are close enough to engage: stop any transit and enter COMBAT
            Settings.CurrentState = "COMBAT"
            stopTween()

            -- SUSPENSION: If grip animation is playing (Server registered), freeze character
            if isMobGripped(target) then
                root.Velocity = Vector3.zero
                return
            end

            -- DOWNED LOGIC (TP ON TOP & RANGE CHECK)
            if isMobDowned(target) then
                local tPart = target:FindFirstChild("HumanoidRootPart")
                if tPart then
                    -- Position: "On top (map wise)" -> 3 studs straight up to avoid clipping/flinging
                    local gripPosition = tPart.Position + Vector3.new(0, 3.0, 0)
                    local distFromSpot = (root.Position - gripPosition).Magnitude

                    -- "Teleport ONCE... detect if not in range, if not then TP again"
                    -- We use a 2-stud tolerance. If we are within 2 studs of the sweet spot, we stop TPing.
                    if distFromSpot > 2 then
                        pcall(function()
                            root.CFrame = CFrame.new(gripPosition, tPart.Position) -- TP to spot, look at mob
                            root.Velocity = Vector3.zero
                        end)
                    else
                        -- We are in position. Stop velocity to prevent sliding off.
                        root.Velocity = Vector3.zero
                    end
                end
                -- RETURN here so we DO NOT run the normal hover/dodge logic below
                return
            end

            -- STANDARD COMBAT MOVEMENT (Hover/Dodge for alive mobs)
            local isGiant = target.Name:lower():find("giant")
            local dynamicDist = isGiant and (Settings.Distance * 2.5) or Settings.Distance
            local offset = dynamicDist
            local vDir = (Settings.PositionMode == "Above" and 1 or -1) * offset

            local targetPos = tPart.Position + Vector3.new(0, vDir, 0)

            if Settings.IsDodging then
                local side = (math.floor(tick()*2) % 2 == 0 and 1 or -1)
                targetPos = targetPos + (tPart.CFrame.RightVector * side * Settings.DodgeDistance)
            end

            pcall(function()
                root.CFrame = CFrame.lookAt(targetPos, tPart.Position)
                root.Velocity = Vector3.zero
            end)

            -- Reset spawn visit tracking
            for _, folder in pairs(sortedFolders) do
                spawnVisitedTick[folder] = nil
            end
        end
    end
end)

-- ===== Assassin handler (world-model search + pivot tween) =====
local ASSASSIN_FOLDER_NAME = "Assassin"
local ASSASSIN_NAMES = { "Assassin", "Wind Assassin", "Lightning Assassin" }
local ASSASSIN_SPAWN_WAIT = 8 -- seconds to wait for assassin to render after tween/teleport
local TELEPORT_THRESHOLD = 3000
local OUT_OF_MAP_Y = -200

-- Helper: get the model pivot CFrame (preferred GetPivot, then Pivot.WorldPivot, then PrimaryPart, then first BasePart)
local function getModelWorldPivotCFrame(model)
    if not model then return nil end

    local ok, pivot = pcall(function() return model:GetPivot() end)
    if ok and pivot then return pivot end

    local pivotObj = model:FindFirstChild("Pivot")
    if pivotObj then
        local success, worldPivot = pcall(function() return pivotObj.WorldPivot end)
        if success and worldPivot then
            if typeof(worldPivot) == "CFrame" then
                return worldPivot
            elseif type(worldPivot) == "table" and worldPivot.Position then
                return CFrame.new(worldPivot.Position)
            end
        end
    end

    if model.PrimaryPart then
        return model.PrimaryPart.CFrame
    end

    for _, part in ipairs(model:GetDescendants()) do
        if part:IsA("BasePart") then
            return part.CFrame
        end
    end

    return nil
end

-- Helper: find any world model matching assassin variant names
local function findAssassinModelInWorld()
    for _, name in ipairs(ASSASSIN_NAMES) do
        local inst = WORLD_CHARACTERS:FindFirstChild(name)
        if inst and inst:IsA("Model") then
            return inst
        end
    end
    -- fallback: try case-insensitive search for "assassin" in model names
    for _, mob in pairs(WORLD_CHARACTERS:GetChildren()) do
        if mob:IsA("Model") then
            local nm = tostring(mob.Name):lower()
            if nm:find("assassin") then
                return mob
            end
        end
    end
    return nil
end

-- Helper: tween player root to a target CFrame, with teleport fallback for extreme distances or out-of-map starts
local function tweenPlayerToCFrame(targetCFrame)
    if Settings.Unloaded then return false end
    if not targetCFrame or typeof(targetCFrame) ~= "CFrame" then return false end
    local char = LocalPlayer.Character
    if not char then return false end
    local root = char:FindFirstChild("HumanoidRootPart")
    if not root then return false end

    local startPos = root.Position
    local targetPos = targetCFrame.Position
    local dist = (startPos - targetPos).Magnitude

    -- Teleport fallback if starting out of map or extremely far
    if dist > TELEPORT_THRESHOLD or startPos.Y < OUT_OF_MAP_Y then
        pcall(function()
            stopTween()
            root.Velocity = Vector3.zero
            root.CFrame = CFrame.lookAt(targetPos, targetPos + root.CFrame.LookVector)
        end)
        return true
    end

    -- Tween
    stopTween()
    local duration = math.clamp(dist / Settings.TweenSpeed, 0.15, 6)
    local info = TweenInfo.new(duration, Enum.EasingStyle.Linear, Enum.EasingDirection.Out)
    local success, tween = pcall(function()
        return TweenService:Create(root, info, {CFrame = CFrame.lookAt(targetPos, targetPos + root.CFrame.LookVector)})
    end)
    if not success or not tween then
        -- fallback to instant teleport if tween creation fails
        pcall(function()
            root.Velocity = Vector3.zero
            root.CFrame = CFrame.lookAt(targetPos, targetPos + root.CFrame.LookVector)
        end)
        return true
    end

    local completed = false
    tween:Play()
    local conn
    conn = tween.Completed:Connect(function()
        completed = true
        if conn then conn:Disconnect(); conn = nil end
    end)

    -- Wait for tween to finish or abort if farming stops/unloaded
    local startTick = tick()
    while not completed and Settings.Farming and not Settings.Unloaded do
        if tick() - startTick > (duration + 0.5) then break end
        task.wait(0.05)
    end

    if conn then conn:Disconnect(); conn = nil end
    return true
end

-- Standalone Assassin handler (search world models, use pivot position, tween/teleport there)
task.spawn(function()
    while true do
        task.wait(0.6)
        if Settings.Unloaded then break end

        if not Settings.Farming then
            task.wait(1)
            continue
        end

        -- Only run if Assassin is selected
        local assassinSelected = false
        for _, v in ipairs(Settings.SelectedFolders or {}) do
            if v == ASSASSIN_FOLDER_NAME then assassinSelected = true; break end
        end
        if not assassinSelected then
            task.wait(1)
            continue
        end

        -- 1) If any assassin model is already rendered in the world and within render threshold, set as target
        local renderedAssassin = nil
        for _, mob in pairs(WORLD_CHARACTERS:GetChildren()) do
            if mob:IsA("Model") then
                local nm = tostring(mob.Name)
                for _, variant in ipairs(ASSASSIN_NAMES) do
                    if nm == variant then
                        local hum = mob:FindFirstChild("Humanoid")
                        local rootPart = mob:FindFirstChild("HumanoidRootPart") or mob:FindFirstChild("Head")
                        if hum and rootPart and not mob:FindFirstChild("Death") and hum.Health > 0 then
                            local playerRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                            if playerRoot and (playerRoot.Position - rootPart.Position).Magnitude <= RENDER_THRESHOLD then
                                renderedAssassin = mob
                                break
                            end
                        end
                    end
                end
                if renderedAssassin then break end
            end
        end

        if renderedAssassin then
            Settings.Target = renderedAssassin
            task.wait(0.2)
            continue
        end

        -- 2) No rendered assassin within threshold: look for any assassin model under workspace.World.Characters by name
        local worldAssassin = findAssassinModelInWorld()

        -- If found, get its pivot CFrame and tween/teleport there
        local spawnCFrame = nil
        if worldAssassin then
            spawnCFrame = getModelWorldPivotCFrame(worldAssassin)
        end

        -- If not found in world models, try asset folder pivots (defensive) then FolderMap fallback
        if not spawnCFrame then
            if NPC_ASSETS and NPC_ASSETS:FindFirstChild(ASSASSIN_FOLDER_NAME) then
                for _, name in ipairs(ASSASSIN_NAMES) do
                    local asset = NPC_ASSETS.Assassin:FindFirstChild(name)
                    if asset then
                        local ok, cf = pcall(getModelWorldPivotCFrame, asset)
                        if ok and cf then
                            spawnCFrame = cf
                            break
                        end
                    end
                end
            end
        end

        if not spawnCFrame then
            spawnCFrame = FolderMap[ASSASSIN_FOLDER_NAME]
        end

        if not spawnCFrame or typeof(spawnCFrame) ~= "CFrame" then
            warn("Assassin handler: no valid spawn CFrame found; retrying")
            task.wait(1)
            continue
        end

        -- Tween/teleport to the pivot position
        local ok = pcall(tweenPlayerToCFrame, spawnCFrame)
        if not ok then
            warn("Assassin handler: tween/teleport failed; retrying")
            task.wait(1)
            continue
        end

        -- Clear spawn visit tracking so rotation doesn't interfere
        for _, folder in pairs(sortedFolders) do spawnVisitedTick[folder] = nil end

        -- Wait for an assassin to render near that spawn
        local waitStart = tick()
        local foundRendered = nil
        while tick() - waitStart < ASSASSIN_SPAWN_WAIT and Settings.Farming and not Settings.Unloaded do
            for _, mob in pairs(WORLD_CHARACTERS:GetChildren()) do
                if mob:IsA("Model") then
                    local nm = tostring(mob.Name)
                    for _, variant in ipairs(ASSASSIN_NAMES) do
                        if nm == variant then
                            local hum = mob:FindFirstChild("Humanoid")
                            local rootPart = mob:FindFirstChild("HumanoidRootPart") or mob:FindFirstChild("Head")
                            if hum and rootPart and not mob:FindFirstChild("Death") and hum.Health > 0 then
                                local playerRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                                if playerRoot and (playerRoot.Position - rootPart.Position).Magnitude <= RENDER_THRESHOLD then
                                    foundRendered = mob
                                    break
                                end
                            end
                        end
                    end
                    if foundRendered then break end
                end
            end
            if foundRendered then break end
            task.wait(0.25)
        end

        if foundRendered then
            Settings.Target = foundRendered
            task.wait(0.2)
        else
            -- Short attack sweep at spawn to try to trigger spawn/render
            local attackStart = tick()
            while tick() - attackStart < 5 and Settings.Farming and not Settings.Unloaded do
                pcall(function() castSkill("LightAttack", 1) end)
                task.wait(0.03)
                pcall(function() castSkill("LightAttack", 0) end)
                task.wait(0.12)
            end
        end
    end
end)

-- ===== Giant handler that resolves Position attribute and falls back to spawn =====
local GIANT_FOLDER_NAME = "Giant"
local GIANT_NAMES = { "Giant", "Mountain Giant", "Forest Giant", "Polybotes" } -- extend as needed
local GIANT_SPAWN_WAIT = 8
task.spawn(function()
    local lastAttemptTick = 0
    while true do
        task.wait(1)
        if Settings.Unloaded then break end
        if not Settings.Farming then continue end

        -- Only run when Giant is selected
        if not table.find(Settings.SelectedFolders, GIANT_FOLDER_NAME) then continue end

        -- Find a rendered giant model in WORLD_CHARACTERS
        local foundGiant = nil
        for _, model in ipairs(WORLD_CHARACTERS:GetChildren()) do
            if not model or not model:IsA("Model") then continue end
            local nameLower = model.Name:lower()
            for _, gname in ipairs(GIANT_NAMES) do
                if nameLower:find(gname:lower()) then
                    foundGiant = model
                    break
                end
            end
            if foundGiant then break end
        end

        -- Helper: robustly resolve a Vector3 position from the model using multiple fallbacks
        local function resolveGiantPosition(model)
            if not model then return nil end

            -- 1) Attribute "Position"
            local ok, attr = pcall(function() return model:GetAttribute("Position") end)
            if ok and attr then
                if typeof(attr) == "Vector3" then return attr end
                if typeof(attr) == "CFrame" then return attr.Position end
            end

            -- 2) Attribute "WorldPivot" or "Pivot" (common property names)
            ok, attr = pcall(function() return model:GetAttribute("WorldPivot") end)
            if ok and attr then
                if typeof(attr) == "Vector3" then return attr end
                if typeof(attr) == "CFrame" then return attr.Position end
            end
            ok, attr = pcall(function() return model:GetAttribute("Pivot") end)
            if ok and attr then
                if typeof(attr) == "Vector3" then return attr end
                if typeof(attr) == "CFrame" then return attr.Position end
            end

            -- 3) model:GetPivot() (returns CFrame for models that support it)
            ok, attr = pcall(function() return model:GetPivot() end)
            if ok and attr and typeof(attr) == "CFrame" then
                return attr.Position
            end

            -- 4) PrimaryPart position
            if model.PrimaryPart and model.PrimaryPart:IsA("BasePart") then
                return model.PrimaryPart.Position
            end

            -- 5) Common parts fallback (HumanoidRootPart, Head)
            local hrp = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Head")
            if hrp and hrp:IsA("BasePart") then
                return hrp.Position
            end

            return nil
        end

        if foundGiant then
            local pos = resolveGiantPosition(foundGiant)
            if pos then
                local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                if root then
                    -- teleport to a safe vantage point slightly above the resolved position
                    local safePos = pos + Vector3.new(0, 3, 0)
                    pcall(function()
                        root.CFrame = CFrame.new(safePos, pos)
                        root.Velocity = Vector3.zero
                    end)
                    lastAttemptTick = tick()
                    task.wait(GIANT_SPAWN_WAIT)
                end
            else
                print("No position attribute found on the rendered giant; fallback to folder spawn")
                local coord = FolderMap[GIANT_FOLDER_NAME]
                if coord and (tick() - lastAttemptTick > (GIANT_SPAWN_WAIT - 1)) then
                    moveTo(coord)
                    lastAttemptTick = tick()
                end
            end
        else
            -- No rendered giant model found: fallback to folder spawn coordinate
            local coord = FolderMap[GIANT_FOLDER_NAME]
            if coord and (tick() - lastAttemptTick > (GIANT_SPAWN_WAIT - 1)) then
                moveTo(coord)
                lastAttemptTick = tick()
            end
        end
    end
end)


-- ================ UNLOAD / CLEANUP ================
local function UnloadScript()
    -- mark unloaded so loops exit quickly
    Settings.Unloaded = true
    Settings.Farming = false

    -- clear state
    Settings.Target = nil
    Settings.IsDodging = false
    Settings.IsGripping = false
    Settings.LastGripTime = 0
    Settings.CurrentState = "IDLE"

    -- stop tweens and disconnect any active connections
    stopTween()

    -- disconnect heartbeat connection if present
    if hbConn and hbConn.Connected then
        pcall(function() hbConn:Disconnect() end)
        hbConn = nil
    end

    -- clear spawn trackers
    spawnVisitedTick = {}
    spawnDeadUntil = {}

    -- small delay then ensure no skills fire
    task.delay(0.05, function()
        Settings.Target = nil
    end)
end

-- Expose UnloadScript so you can call it from console or UI: call UnloadScript() or _G.UnloadAutoFarm()
_G.UnloadAutoFarm = UnloadScript

-- Example toggle helper (call this from your UI code)
local function SetFarming(enabled)
    if Settings.Unloaded then return end
    Settings.Farming = enabled and true or false
    if not Settings.Farming then
        -- immediate cleanup on toggle off
        Settings.Target = nil
        Settings.IsDodging = false
        Settings.IsGripping = false
        stopTween()
        Settings.CurrentState = "IDLE"
    end
end

-- End of patched script.
-- Call SetFarming(true) to start, SetFarming(false) to stop, and call UnloadScript() or _G.UnloadAutoFarm() to fully unload.


-- ================ SAVIOUR QUEST HANDLER (Full Teleport + Instant Chest) ================
-- Assumes these globals/functions exist in your script:
-- GlobalEvents, LocalPlayer, Settings, NPC_ASSETS, FolderMap, moveTo, stopTween, castSkill, VirtualUser, activeTween

local ProximityPromptService = game:GetService("ProximityPromptService")

local SAVIOUR_SPAWN_CFRAME = CFrame.new(-4883.3173828125, 24.07501220703125, 4399)
local CARRY_REMOTE = GlobalEvents:WaitForChild("requestSkill")
local CIVILIAN_NAMES = { ["Jun Yi"] = true, ["Ruo Yan"] = true }
local CAGE_DAMAGE_THRESHOLD = 500000
local CHEST_COLLECT_DISTANCE = 8

-- Saviour-specific tuning
local RETRY_COOLDOWN = 3 -- Seconds to wait to ensure carry registered before teleporting

-- Approach offset configuration
local CAGE_OFFSET_X = 1
local CAGE_APPROACH_HEIGHT = 1.2

-- Instant prompt connection (scoped to Saviour chest phase)
local ChestInstantConn = nil
local function enableChestInstant()
    if ChestInstantConn or (type(fireproximityprompt) ~= "function") then return end
    ChestInstantConn = ProximityPromptService.PromptButtonHoldBegan:Connect(function(prompt)
        -- Only auto-fire prompts near the chest collection moment; no filtering needed because we enable
        -- right before chest collection loop and disable immediately after.
        pcall(function() fireproximityprompt(prompt) end)
    end)
end

local function disableChestInstant()
    if ChestInstantConn then
        pcall(function() ChestInstantConn:Disconnect() end)
        ChestInstantConn = nil
    end
end

-- [[ HELPERS ]] --

-- Checks for [Username]_CarrySeat as a direct descendant of the character
local function isCarried(civilian)
    local char = LocalPlayer.Character
    if not char then return false end

    local carrySeatName = LocalPlayer.Name .. "_CarrySeat"
    if char:FindFirstChild(carrySeatName) then
        return true
    end

    -- Fallback check for civilian ragdoll state
    if civilian then
        local leftArm = civilian:FindFirstChild("Left Arm") or civilian:FindFirstChild("LeftArm")
        if leftArm then
            return not leftArm:FindFirstChild("RagdollColisionPart")
        end
    end
    return false
end

local function getCageCFrame(cage)
    if not cage then return nil end
    local ok, pivot = pcall(function() return cage:GetPivot() end)
    if ok and pivot then return pivot end
    if cage.PrimaryPart then return cage.PrimaryPart.CFrame end
    for _, part in ipairs(cage:GetDescendants()) do
        if part:IsA("BasePart") then return part.CFrame end
    end
    return nil
end

local function computeApproachCFrameForCage(cageCFrame)
    if not cageCFrame then return nil end
    local cagePos = cageCFrame.Position
    local offsetVec = (cageCFrame.RightVector * CAGE_OFFSET_X) + Vector3.new(0, CAGE_APPROACH_HEIGHT, 0)
    local approachPos = cagePos + offsetVec
    return CFrame.new(approachPos, cagePos)
end

local function fireCarryVariant(variant)
    pcall(function()
        local buf = (variant == 1)
            and buffer.fromstring("\005\000\000\000Carry\001\000\000\000\000")
            or  buffer.fromstring("\005\000\000\000Carry\000\000\000\000\000")
        CARRY_REMOTE:FireServer({ buffer = buf, blobs = {} })
    end)
end

local function tryTriggerPrompt(prompt)
    if not prompt then return false end
    -- Prefer exploit instant trigger if available
    if type(fireproximityprompt) == "function" then
        local ok = pcall(function() fireproximityprompt(prompt, 1) end)
        if ok then return true end
    end
    -- Fallbacks
    local ok = pcall(function() prompt:InputHoldBegin() end)
    if ok then pcall(function() prompt:InputHoldEnd() end); return true end
    ok = pcall(function() prompt:FireServer() end)
    if ok then return true end
    ok = pcall(function() prompt:Trigger() end)
    if ok then return true end
    return false
end

local function teleportCharacterAndCivilian(char, civilian, targetCFrame)
    if not char then return end
    local root = char:FindFirstChild("HumanoidRootPart")
    pcall(function()
        if root then
            root.Velocity = Vector3.zero
            root.CFrame = targetCFrame
        end
    end)
    pcall(function()
        if char.PrimaryPart then char:SetPrimaryPartCFrame(targetCFrame) end
    end)
    if civilian and civilian:IsA("Model") then
        pcall(function()
            local rp = civilian.PrimaryPart
                or civilian:FindFirstChild("HumanoidRootPart")
                or civilian:FindFirstChildWhichIsA("BasePart")
            if rp then rp.CFrame = targetCFrame * CFrame.new(0, 0, 1) end
        end)
    end
    task.wait(0.12)
    if root then root.Velocity = Vector3.zero end
end

local function resetHandlerState()
    Settings.InternalPause = false
    stopTween()
    Settings.CurrentState = "IDLE"
    activeTween = nil
end

-- [[ MAIN LOOP ]] --

task.spawn(function()
    while true do
        task.wait(0.5)
        if not Settings.Farming then
            resetHandlerState()
            task.wait(1)
            continue
        end

        local selected = false
        for _, v in ipairs(Settings.SelectedFolders or {}) do
            if v == "Saviour Quest" then selected = true; break end
        end
        if not selected then
            resetHandlerState()
            task.wait(1)
            continue
        end

        local world = workspace:FindFirstChild("World")
        local interactables = world and world:FindFirstChild("Characters") and world.Characters:FindFirstChild("Interactables")
        if not interactables then
            resetHandlerState()
            task.wait(1)
            continue
        end

        local cage = interactables:FindFirstChild("Cage")
        if not cage then
            resetHandlerState()
            task.wait(1)
            continue
        end

        -- INSTANT TELEPORT TO CAGE (flipped approach)
        local cageCFrame = getCageCFrame(cage)
        if cageCFrame then
            local approach = computeApproachCFrameForCage(cageCFrame)
            if approach then
                local flip = CFrame.Angles(0, math.pi, 0)
                local flippedApproach = approach * flip

                local char = LocalPlayer.Character
                if char and char:FindFirstChild("HumanoidRootPart") then
                    stopTween()
                    char.HumanoidRootPart.Velocity = Vector3.zero
                    char.HumanoidRootPart.CFrame = flippedApproach
                    task.wait(0.12)
                end
            end
        end

        -- Damage Check Logic
        local dmgVal = 0
        local ok, folder = pcall(function()
            return cage:FindFirstChild("DamageFolder")
               and cage.DamageFolder:FindFirstChild("DamageFolder")
               and cage.DamageFolder.DamageFolder:FindFirstChild("DamageValue")
        end)
        if ok and folder and folder:IsA("NumberValue") then dmgVal = folder.Value end

        -- Attack Loop
        if cage.Parent and (dmgVal <= CAGE_DAMAGE_THRESHOLD) then
            Settings.InternalPause = false
            local attackStart = tick()
            while Settings.Farming and cage and cage.Parent do
                local curVal = 0
                pcall(function() curVal = cage.DamageFolder.DamageFolder.DamageValue.Value end)
                if curVal > CAGE_DAMAGE_THRESHOLD then break end

                pcall(function() castSkill("LightAttack", 1) end)
                task.wait(0.03)
                pcall(function() castSkill("LightAttack", 0) end)
                task.wait(0.12)
                if tick() - attackStart > 120 then break end
            end
            task.wait(0.2)
        end

        -- Handle Civilian
        if (dmgVal > CAGE_DAMAGE_THRESHOLD) or not (cage and cage.Parent) then
            local civilian = nil
            for _, child in ipairs(interactables:GetChildren()) do
                if child:IsA("Model") and CIVILIAN_NAMES[child.Name] then civilian = child; break end
            end

            if not civilian then
                resetHandlerState()
                task.wait(0.8)
                continue
            end

            -- Smart Carry Retry Loop
            if not isCarried(civilian) then
                local carryStart = tick()
                while tick() - carryStart < 15 and not isCarried(civilian) and Settings.Farming do
                    fireCarryVariant(1)
                    task.wait(0.1)
                    fireCarryVariant(0)

                    local step = 0
                    while step < RETRY_COOLDOWN do
                        if isCarried(civilian) then break end
                        task.wait(0.1)
                        step = step + 0.1
                    end
                end
            end

            -- INSTANT TELEPORT HOME (Verified Carry)
            if isCarried(civilian) then
                local char = LocalPlayer.Character
                if char then
                    Settings.InternalPause = true
                    stopTween()
                    -- Instantly move both player and civilian to spawn
                    teleportCharacterAndCivilian(char, civilian, SAVIOUR_SPAWN_CFRAME)
                    task.wait(0.4)
                end

                -- Chest Logic (Instant prompt enabled during this phase only)
                local debris = world and world:FindFirstChild("Misc") and world.Misc:FindFirstChild("Debris")
                local chest = debris and debris:FindFirstChild("TreasureChest")

                local chestWaitStart = tick()
                while not chest and tick() - chestWaitStart < 12 do
                    task.wait(0.4)
                    chest = debris:FindFirstChild("TreasureChest")
                end

                if chest then
                    -- Enable instant prompt handling for proximity prompts during chest collection
                    enableChestInstant()

                    local collectPrompt = nil
                    if chest:FindFirstChild("Collect") and chest.Collect:FindFirstChild("Collect") then
                        collectPrompt = chest.Collect.Collect
                    end

                    while chest and chest.Parent and Settings.Farming do
                        local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                        if not root then break end

                        local chestPos = (chest:IsA("BasePart") and chest.Position)
                            or (chest.PrimaryPart and chest.PrimaryPart.Position)
                            or (chest:FindFirstChildWhichIsA("BasePart").Position)

                        if (root.Position - chestPos).Magnitude > CHEST_COLLECT_DISTANCE then
                            root.CFrame = CFrame.new(chestPos + Vector3.new(0, 3, 0))
                            root.Velocity = Vector3.zero
                            task.wait(0.12)
                        end

                        if collectPrompt then
                            -- Prefer direct instant fire, fallback to tryTriggerPrompt
                            local ok = false
                            if type(fireproximityprompt) == "function" then
                                ok = pcall(function() fireproximityprompt(collectPrompt, 1) end)
                            end
                            if not ok then
                                tryTriggerPrompt(collectPrompt)
                            end
                        else
                            VirtualUser:CaptureController()
                            VirtualUser:ClickButton1(Vector2.new())
                        end

                        task.wait(0.18)
                        chest = debris:FindFirstChild("TreasureChest")
                    end

                    -- Disable instant prompt handling after chest collection phase
                    disableChestInstant()
                end

                resetHandlerState()
                task.wait(1)
            else
                resetHandlerState()
                task.wait(1)
            end
        end
    end
end)


-- ================ UI SETUP (RAYFIELD) ================
local Rayfield = loadstring(game:HttpGet("https://sirius.menu/rayfield"))()
local Window = Rayfield:CreateWindow({
    Name = "Fortuitous Encounter", Theme = "Dark",
    LoadingTitle = "Murim Cultivation",
    LoadingSubtitle = "by S.V.A.I.N.",
    ShowText = "Murim"})
local MainTab = Window:CreateTab("Auto Farm")
local PriorityTab = Window:CreateTab("Priorities")
local RefineTab = Window:CreateTab("Refine")
local SettingsTab = Window:CreateTab("Settings")

ToggleUIKeybind = RightControl
local AllGroups = {"Bandit","Luo Wuji","Dwarf","Dryad","Treeling","Giant","Assassin","Jinmok","Huo Tian","Qin Chen","Liu Mei","Saviour Quest"}

MainTab:CreateToggle({
    Name = "ENABLE",
    CurrentValue = false,
    Callback = function(v)
        Settings.Farming = v
        if v then refreshSortedFolders() end
    end
})

MainTab:CreateDropdown({
    Name = "Groups",
    Options = AllGroups,
    MultipleOptions = true,
    Callback = function(v)
        Settings.SelectedFolders = v
        refreshSortedFolders()
    end
})

MainTab:CreateSlider({
    Name = "Tween Speed",
    Range = {50, 600},
    Increment = 10,
    CurrentValue = Settings.TweenSpeed,
    Callback = function(v) Settings.TweenSpeed = v end
})

MainTab:CreateSlider({
    Name = "Attack Dist",
    Range = {0, 50},
    Increment = 1,
    CurrentValue = Settings.Distance,
    Callback = function(v) Settings.Distance = v end
})

MainTab:CreateDropdown({
    Name = "Position",
    Options = {"Above", "Below"},
    CurrentOption = {"Above"},
    CurrentValue = Settings.PositionMode,
    Callback = function(v) Settings.PositionMode = v end
})

-- NEW DODGE SETTINGS UI
MainTab:CreateSection("Dodge Configuration")

MainTab:CreateSlider({
    Name = "Dodge Distance",
    Range = {10, 100},
    Increment = 5,
    CurrentValue = Settings.DodgeDistance,
    Callback = function(v) Settings.DodgeDistance = v end
})

MainTab:CreateSlider({
    Name = "Dodge Duration (Seconds)",
    Range = {0.1, 2.0},
    Increment = 0.1,
    CurrentValue = Settings.DodgeDuration,
    Callback = function(v) Settings.DodgeDuration = v end
})

MainTab:CreateSlider({
    Name = "Dodge Cooldown (Seconds)",
    Range = {0, 5.0},
    Increment = 0.1,
    CurrentValue = Settings.DodgeCooldown,
    Callback = function(v) Settings.DodgeCooldown = v end
})

MainTab:CreateSection("")
PriorityTab:CreateSection("Best Settings: Qin Chen - 5 | Jinmok - 4 | Liu Mei - 3 | Dryad - 3 | Huo Tian - 2")

for _, n in ipairs(AllGroups) do
    Settings.PriorityUIElements[n] = PriorityTab:CreateSlider({
        Name = n .. " Prio",
        Range = {1, 10},
        Increment = 1,
        CurrentValue = Settings.MobPriorities[n] or 1,
        Callback = function(val)
            Settings.MobPriorities[n] = val
            refreshSortedFolders()
        end
    })
end

-- ================ AUTO-REFINE ================
_G.AlchemyHeartbeat = false
task.wait(0.1)
_G.AlchemyHeartbeat = true

_G.AlchemyState = _G.AlchemyState or {
    LastStartTime = 0,
    ActiveData = nil,
    IsProcessing = false,
}

local player = Players.LocalPlayer
local InventoryCore = player:WaitForChild("PlayerGui"):WaitForChild("Inventory"):WaitForChild("Core")
local HotbarPath = InventoryCore:WaitForChild("Hotbar")
local BackpackMain = InventoryCore:WaitForChild("Backpack"):WaitForChild("Main")

local isRefineAuto = false
local refineFarmMode = "Current Location"
local filterMode = "ALL"
local targetYears = {}
local selectedItems = {}
local targetWaitTime = 8.0
local safeHeight = 1500
local savedPosition = nil
local pendingReturn = false
local allModePreference = "LowestYear"

local function getInventoryItems()
    local items = {}
    local containers = {HotbarPath, BackpackMain}
    for _, container in pairs(containers) do
        for _, slot in pairs(container:GetChildren()) do
            local toolName = slot:FindFirstChild("ToolName", true)
            local toolTip = slot:FindFirstChild("ToolTip")
            if toolName and toolTip then
                local ttLabel = toolTip:FindFirstChild("TextLabel")
                if ttLabel and (ttLabel.Text:find("Edible")) then
                    table.insert(items, toolName.Text)
                end
            end
        end
    end
    return items
end

local function selectBestItem()
    local bestName, bestYearNum, bestCount = nil, math.huge, -1

    for _, container in pairs({HotbarPath, BackpackMain}) do
        for _, slot in pairs(container:GetChildren()) do
            local tt = slot:FindFirstChild("ToolTip")
            if tt and tt:FindFirstChild("TextLabel") and tt.TextLabel.Text:find("Edible") then
                local nameLabel = slot:FindFirstChild("ToolName", true)
                local stackLabel = slot:FindFirstChild("Stack", true)

                if nameLabel then
                    local nameText = nameLabel.Text
                    local herbYearStr = nameText:match("%d+")
                    local herbYearNum = herbYearStr and tonumber(herbYearStr) or nil
                    local count = stackLabel and tonumber(stackLabel.Text:match("%d+")) or 0

                    local match = false
                    if filterMode == "ALL" then match = true
                    elseif filterMode == "EXACT" then
                        local yearMatch = (#targetYears == 0) or (herbYearStr and table.find(targetYears, herbYearStr))
                        local nameMatch = (#selectedItems == 0) or table.find(selectedItems, nameText)
                        if yearMatch and nameMatch then match = true end
                    elseif filterMode == "YEAR" then
                        local yearMatch = (#targetYears == 0) or (herbYearStr and table.find(targetYears, herbYearStr))
                        if yearMatch then match = true end
                    end

                    if match then
                        if filterMode == "ALL" then
                            if allModePreference == "LowestYear" then
                                local compareYear = herbYearNum or math.huge
                                if (compareYear < bestYearNum) or (compareYear == bestYearNum and count > bestCount) then
                                    bestName = nameText; bestYearNum = compareYear; bestCount = count
                                end
                            else
                                if (count > bestCount) or (count == bestCount and (herbYearNum or math.huge) < bestYearNum) then
                                    bestName = nameText; bestYearNum = herbYearNum or math.huge; bestCount = count
                                end
                            end
                        else
                            if count > bestCount then
                                bestName = nameText; bestYearNum = herbYearNum or math.huge; bestCount = count
                            end
                        end
                    end
                end
            end
        end
    end
    return bestName
end

local function handleSuspension(enable)
    local char = player.Character; local root = char and char:FindFirstChild("HumanoidRootPart"); local hum = char and char:FindFirstChild("Humanoid")
    if not root or not hum then return end
    local floorName = player.Name .. "_PhysFloor"
    if enable and refineFarmMode == "Safe" then
        if not savedPosition or root.Position.Y < (safeHeight - 100) then savedPosition = root.CFrame end
        local floor = workspace:FindFirstChild(floorName) or Instance.new("Part")
        floor.Name = floorName; floor.Size = Vector3.new(20, 1, 20); floor.Anchored = true; floor.Transparency = 1; floor.CFrame = CFrame.new(root.Position.X, safeHeight - 3.2, root.Position.Z); floor.Parent = workspace
        root.CFrame = CFrame.new(root.Position.X, safeHeight, root.Position.Z); task.wait(0.1); hum:ChangeState(Enum.HumanoidStateType.Landed)
    elseif not enable then
        if _G.AlchemyState.ActiveData then pendingReturn = true
        else
            local floor = workspace:FindFirstChild(floorName); if floor then floor:Destroy() end
            if savedPosition then root.CFrame = savedPosition; savedPosition = nil end
            pendingReturn = false
        end
    end
end

local function finishLogic()
    if not _G.AlchemyState.ActiveData then _G.AlchemyState.IsProcessing = false; return end
    local elapsed = tick() - _G.AlchemyState.LastStartTime
    local remaining = targetWaitTime - elapsed
    if remaining > 0 then task.wait(remaining) end
    if _G.AlchemyState.ActiveData then
        local data = _G.AlchemyState.ActiveData; _G.AlchemyState.ActiveData = nil
        finishRF:InvokeServer(true, unpack(data))
        task.wait(2)
    end
    _G.AlchemyState.IsProcessing = false
    if pendingReturn or not isRefineAuto then handleSuspension(false) end
end

local function tryStartCycle()
    if not isRefineAuto or _G.AlchemyState.IsProcessing or _G.AlchemyState.ActiveData then return end
    local item = selectBestItem()
    if item then
        _G.AlchemyState.IsProcessing = true
        handleSuspension(true)
        equipRF:InvokeServer(item); task.wait(0.6); activateRF:InvokeServer(item, 1)
        task.delay(4, function() if _G.AlchemyState.IsProcessing and not _G.AlchemyState.ActiveData then _G.AlchemyState.IsProcessing = false end end)
    end
end

-- ================ REFINE UI ================
RefineTab:CreateToggle({
    Name = "Toggle Refinement",
    CurrentValue = false,
    Callback = function(Value)
        isRefineAuto = Value
        if isRefineAuto then
            _G.AlchemyState.IsProcessing = false
            if _G.AlchemyState.ActiveData then task.spawn(finishLogic) else tryStartCycle() end
        else
            handleSuspension(false)
        end
    end,
})

RefineTab:CreateSection("ALL = Any | EXACT = Specific herb/s | YEAR = All (__)-year herbs")

RefineTab:CreateDropdown({
    Name = "Selection Filter",
    Options = {"ALL", "EXACT", "YEAR"},
    CurrentOption = {"ALL"},
    MultipleOptions = false,
    Callback = function(Option) filterMode = Option[1] end,
})

local YearDropdown = RefineTab:CreateDropdown({
    Name = "Target Year Level",
    Options = {"1", "10", "100", "1000"},
    CurrentOption = {},
    MultipleOptions = true,
    Callback = function(Options) targetYears = Options end,
})

local HerbDropdown = RefineTab:CreateDropdown({
    Name = "Herb(s) to use",
    Options = getInventoryItems(),
    CurrentOption = {},
    MultipleOptions = true,
    Callback = function(Options) selectedItems = Options end,
})

RefineTab:CreateDropdown({
    Name = "ALL Mode Preference",
    Options = {"Lowest Year First", "Highest Count First"},
    CurrentOption = {"Lowest Year First"},
    MultipleOptions = false,
    Callback = function(Option)
        if Option[1] == "Lowest Year First" then allModePreference = "LowestYear" else allModePreference = "HighestCount" end
    end,
})

RefineTab:CreateDropdown({
    Name = "Refinement Location",
    Options = {"Current Location", "Safe"},
    CurrentOption = {"Current Location"},
    MultipleOptions = false,
    Callback = function(Option) refineFarmMode = Option[1] end,
})

RefineTab:CreateButton({
    Name = "Refresh Herb List",
    Callback = function()
        HerbDropdown:Refresh(getInventoryItems())
        Rayfield:Notify({Title = "Inventory Updated", Content = "Herb list refreshed.", Duration = 3})
    end,
})

--Settings Tab
SettingsTab:CreateParagraph({Title = "Anti-AFK Status:", Content = "ACTIVE"})

SettingsTab:CreateSection("Unload")
SettingsTab:CreateButton({
    Name = "UNLOAD SCRIPT",
    Callback = function()
        -- Mark settings as unloaded and stop farming
        Settings.Unloaded = true
        Settings.Farming = false
        Settings.Target = nil
        Settings.IsDodging = false
        Settings.IsGripping = false
        Settings.CurrentState = "IDLE"

        -- Stop any active tween
        pcall(stopTween)

        -- Disconnect heartbeat connection
        if hbConn and hbConn.Connected then
            pcall(function() hbConn:Disconnect() end)
            hbConn = nil
        end

        -- Always call both unload routines if they exist
        if type(_G.UnloadAutoFarm) == "function" then
            pcall(_G.UnloadAutoFarm)
        end
        if type(UnloadScript) == "function" then
            pcall(UnloadScript)
        end

        -- UI and global cleanup
        pcall(function() Rayfield:Destroy() end)
        _G.UnloadAutoFarm = nil
        _G.AlchemyHeartbeat = false
    end
})

-- ================ AUTO RESET LOOP (10 MINUTES) ================
task.spawn(function()
    while true do
        -- Wait 600 seconds (10 minutes)
        task.wait(600)

        -- Stop loop if script is unloaded
        if Settings.Unloaded then break end

        -- Only reset if Farming is currently enabled
        if Settings.Farming then
            pcall(function()
                -- Uses the ResetRemote defined at the top of your script 
                ResetRemote:InvokeServer()
            end)
        end
    end
end)

Rayfield:LoadConfiguration()

-- ================ REFINE LISTENERS ================
startRE.OnClientEvent:Connect(function(...)
    _G.AlchemyState.ActiveData = {...}; _G.AlchemyState.LastStartTime = tick()
    if isRefineAuto then task.spawn(finishLogic) end
end)

task.spawn(function()
    while _G.AlchemyHeartbeat do
        if isRefineAuto then
            local timeSinceLast = tick() - _G.AlchemyState.LastStartTime
            if not _G.AlchemyState.ActiveData and not _G.AlchemyState.IsProcessing then
                if timeSinceLast > (targetWaitTime + 4) then tryStartCycle() end
            end
        end
        task.wait(1.5)
    end
end)

Rayfield:Notify({Title = "Loaded", Content = "Enjoy", Duration = 5})
