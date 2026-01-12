--[[
    Wabi Sabi BBL ported to severe
]]

if not getgenv then getgenv = function() return _G end end

local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage") or game:FindFirstChild("ReplicatedStorage")
local Camera = Workspace.CurrentCamera

-- constatns and config
local CONFIG = {
    Offsets = {
        Primitive = 0x148, 
        -- matrix rotation offsets
        RotX = 0xC8, 
        RotY = 0xD4, 
        RotZ = 0xE0
    },
    Colors = {
        Background = Color3.fromRGB(5, 10, 16),
        Panel      = Color3.fromRGB(18, 28, 40),
        Accent     = Color3.fromRGB(0, 180, 255),
        Text       = Color3.fromRGB(255, 255, 255),
        TextDim    = Color3.fromRGB(150, 150, 150),
        Outline    = Color3.fromRGB(0, 0, 0),
        Button     = Color3.fromRGB(30, 30, 30)
    },
    Keys = {
        Mouse1 = 0x01
    }
}

-- memory and math
local Memory = {}
do
    function Memory.GetAddress(instance)
        if not instance then return 0 end
        local data = instance.Data
        if not data then return 0 end
        return tonumber(data) or tonumber("0x" .. data) or 0
    end

    function Memory.GetLookVectorFromHead(headInstance)
        local address = Memory.GetAddress(headInstance)
        if address == 0 then return nil end

        local primitivePtr = memory.readu64(address + CONFIG.Offsets.Primitive)
        if not primitivePtr or primitivePtr == 0 then return nil end

        local r02 = memory.readf32(primitivePtr + CONFIG.Offsets.RotX)
        local r12 = memory.readf32(primitivePtr + CONFIG.Offsets.RotY)
        local r22 = memory.readf32(primitivePtr + CONFIG.Offsets.RotZ)

        if r02 ~= r02 or r12 ~= r12 or r22 ~= r22 then return nil end

        return Vector3.new(-r02, -r12, -r22)
    end
end

-- input and screen
local Input = {}
do
    function Input.IsKeyDown(keyCode)
        if keyCode == CONFIG.Keys.Mouse1 then 
            return isleftpressed() 
        end

        local pressedKeys = getpressedkeys()
        if not pressedKeys then return false end

        for _, key in ipairs(pressedKeys) do
            if key == keyCode then return true end
        end
        return false
    end

    function Input.GetMousePosition()
        local pos = getmouseposition()
        if not pos then return Vector2.new(0, 0) end
        return Vector2.new(pos.X, pos.Y)
    end
end

local Screen = {}
do
    function Screen.WorldToScreen(position3D)
        local screenPos, onScreen = Camera:WorldToScreenPoint(position3D)
        return screenPos, onScreen
    end
end

-- physicsssss
local Physics = {}
do
    Physics.State = {
        LastPosition = nil,
        LastTime = 0,
        SmoothVelocity = Vector3.new(0, 0, 0), 
        PrevVelocityY = nil,
        SmoothAccelY = -80 -- Gravity estimate
    }

    function Physics.Reset()
        Physics.State.LastPosition = nil
        Physics.State.LastTime = 0
        Physics.State.SmoothVelocity = Vector3.new(0, 0, 0) 
        Physics.State.PrevVelocityY = nil
    end

    function Physics.LerpVector3(a, b, alpha)
        return Vector3.new(
            a.X + (b.X - a.X) * alpha,
            a.Y + (b.Y - a.Y) * alpha,
            a.Z + (b.Z - a.Z) * alpha
        )
    end

    function Physics.PredictLanding(currentTime, ballPosition, groundY)
        local state = Physics.State
        
        if not state.LastPosition then
            state.LastPosition = ballPosition
            state.LastTime = currentTime
            state.SmoothVelocity = Vector3.new(0, 0, 0)
            state.PrevVelocityY = nil
            return nil, nil
        end

        local deltaTime = currentTime - state.LastTime

        -- Update physics calc every ~30ms to smooth out jitter
        if deltaTime >= 0.03 then
            local displacement = ballPosition - state.LastPosition
            
            -- Calculating distance manually: sqrt(x^2 + y^2 + z^2)
            local dx, dy, dz = displacement.X, displacement.Y, displacement.Z
            local distance = math.sqrt(dx*dx + dy*dy + dz*dz)

            -- Reset ball
            if distance > 50 then
                Physics.Reset()
                return nil, nil
            end

            local currentVelocity = displacement / deltaTime

            -- Calculate Acceleration (Gravity)
            if state.PrevVelocityY then
                local instantaneousAccel = (currentVelocity.Y - state.PrevVelocityY) / deltaTime
                -- Filter outliers for gravity calculation
                if instantaneousAccel < -10 and instantaneousAccel > -250 then
                    state.SmoothAccelY = state.SmoothAccelY + 0.1 * (instantaneousAccel - state.SmoothAccelY)
                end
            end

            state.PrevVelocityY = currentVelocity.Y
            
            -- Smoothing factor for velocity
            state.SmoothVelocity = Physics.LerpVector3(state.SmoothVelocity, currentVelocity, 0.25)
            
            state.LastPosition = ballPosition
            state.LastTime = currentTime
        end

        -- Quadratic equation to find time of impact with groundY
        -- y(t) = y0 + vy*t + 0.5*ay*t^2
        
        -- Safety check: Ensure SmoothVelocity is not nil before accessing Y
        if not state.SmoothVelocity then state.SmoothVelocity = Vector3.new(0, 0, 0) end
        
        local vy = state.SmoothVelocity.Y
        local ay = state.SmoothAccelY
        local y0 = ballPosition.Y
        local targetY = groundY - 5 -- shadow is offset bout like 5 studs

        -- Coefficients: 0.5*ay*t^2 + vy*t + (y0 - targetY) = 0
        local a = 0.5 * ay
        local b = vy
        local c = y0 - targetY

        local discriminant = b*b - 4*a*c
        if discriminant < 0 then return nil, nil end -- idk ball moving up forever

        local sqrtDisc = math.sqrt(discriminant)
        local t1 = (-b - sqrtDisc) / (2*a)
        local t2 = (-b + sqrtDisc) / (2*a)

        -- Find smallest positive time
        local timeToImpact = math.huge
        if t1 > 0 then timeToImpact = math.min(timeToImpact, t1) end
        if t2 > 0 then timeToImpact = math.min(timeToImpact, t2) end

        if timeToImpact == math.huge then return nil, nil end

        -- Project X and Z position at impact time
        local landX = ballPosition.X + state.SmoothVelocity.X * timeToImpact
        local landZ = ballPosition.Z + state.SmoothVelocity.Z * timeToImpact
        
        return Vector3.new(landX, targetY, landZ), timeToImpact
    end
end

-- get them balls
local GameLogic = {}
do
    function GameLogic.FindActiveBall()
        local children = Workspace:GetChildren()
        for _, obj in ipairs(children) do
            if obj and string.sub(obj.Name, 1, 11) == "CLIENT_BALL" then
                if not obj:FindFirstChildOfClass("Humanoid") then
                    if obj.ClassName == "MeshPart" then
                        return obj
                    elseif obj.ClassName == "Model" or obj.ClassName == "Folder" then
                        local mesh = nil
                        for _, desc in ipairs(obj:GetDescendants()) do
                            if desc.ClassName == "MeshPart" then 
                                mesh = desc 
                                break 
                            end
                        end
                        if mesh then return mesh end
                    end
                end
            end
        end
        return nil
    end

    function GameLogic.ResizeBalls(size)
        if not ReplicatedStorage then return end
        local assets = ReplicatedStorage:FindFirstChild("Assets")
        if not assets then return end
        local ballFolder = assets:FindFirstChild("Ball")
        
        if ballFolder then
            pcall(function()
                for _, model in ipairs(ballFolder:GetChildren()) do
                    if model.ClassName == "Model" then
                        for _, part in ipairs(model:GetDescendants()) do
                            if part.ClassName == "MeshPart" then
                                part.Size = Vector3.new(size, size, size)
                            end
                        end
                    end
                end
            end)
        end
    end
end

-- UIUIUIUI
local Interface = {}
do
    Interface.State = {
        IsOpen = true,
        Tabs = {},
        ActiveTab = nil,
        Flags = {},
        Drag = { Active = false, Start = Vector2.new(0,0), WindowStart = Vector2.new(100, 100) }, -- Fix: Vector2.zero
        Position = Vector2.new(100, 100),
        MouseState = { Held = false, Clicked = false }
    }

    function Interface.UpdateInput()
        local isMouseDown = Input.IsKeyDown(CONFIG.Keys.Mouse1)
        
        if isMouseDown and not Interface.State.MouseState.Held then
            Interface.State.MouseState.Clicked = true
            Interface.State.MouseState.Held = true
        elseif not isMouseDown then
            Interface.State.MouseState.Held = false
            Interface.State.MouseState.Clicked = false
        else
            Interface.State.MouseState.Clicked = false
        end
    end

    function Interface.CreateTab(name)
        local tab = { Name = name, Items = {} }
        table.insert(Interface.State.Tabs, tab)
        if #Interface.State.Tabs == 1 then Interface.State.ActiveTab = tab end
        return tab
    end

    function Interface.AddToggle(tab, name, flag, default, callback)
        local item = { Type = "Toggle", Name = name, Flag = flag, Value = default, Callback = callback }
        Interface.State.Flags[flag] = default
        table.insert(tab.Items, item)
        if callback then callback(default) end
    end

    function Interface.AddSlider(tab, name, flag, min, max, default, callback)
        local item = { Type = "Slider", Name = name, Flag = flag, Value = default, Min = min, Max = max, Callback = callback, IsDragging = false }
        Interface.State.Flags[flag] = default
        table.insert(tab.Items, item)
        if callback then callback(default) end
    end

    function Interface.Draw()
        Interface.UpdateInput()
        local mousePos = Input.GetMousePosition()
        local clicked = Interface.State.MouseState.Clicked
        local held = Interface.State.MouseState.Held

        -- toggle button
        local vpSize = Camera.ViewportSize
        local btnSize = Vector2.new(100, 25)
        local btnPos = Vector2.new((vpSize.X / 2) - (btnSize.X / 2), 10)
        
        local isHoverBtn = (mousePos.X >= btnPos.X and mousePos.X <= btnPos.X + btnSize.X and mousePos.Y >= btnPos.Y and mousePos.Y <= btnPos.Y + btnSize.Y)
        
        DrawingImmediate.FilledRectangle(Vector3.new(btnPos.X - 2, btnPos.Y - 2, 0), Vector3.new(btnSize.X + 4, btnSize.Y + 4, 0), CONFIG.Colors.Outline, 1)
        DrawingImmediate.FilledRectangle(Vector3.new(btnPos.X, btnPos.Y, 0), Vector3.new(btnSize.X, btnSize.Y, 0), isHoverBtn and CONFIG.Colors.Panel or CONFIG.Colors.Button, 1)
        DrawingImmediate.OutlinedText(Vector3.new(btnPos.X + 10, btnPos.Y + 5, 0), 16, CONFIG.Colors.Text, 1, Interface.State.IsOpen and "Close Menu" or "Open Menu", false, nil)

        if isHoverBtn and clicked then
            Interface.State.IsOpen = not Interface.State.IsOpen
            Interface.State.Drag.Active = false
        end

        if not Interface.State.IsOpen then return end

        -- dragging logic
        local winPos = Interface.State.Position
        if clicked then
            local isHoverHeader = (mousePos.X >= winPos.X and mousePos.X <= winPos.X + 550 and mousePos.Y >= winPos.Y and mousePos.Y <= winPos.Y + 40)
            if isHoverHeader then
                Interface.State.Drag.Active = true
                Interface.State.Drag.Start = mousePos
                Interface.State.Drag.WindowStart = winPos
            end
        end

        if Interface.State.Drag.Active and held then
            Interface.State.Position = Interface.State.Drag.WindowStart + (mousePos - Interface.State.Drag.Start)
        elseif not held then
            Interface.State.Drag.Active = false
        end

        -- main win
        winPos = Interface.State.Position -- update local var
        DrawingImmediate.FilledRectangle(Vector3.new(winPos.X - 2, winPos.Y - 2, 0), Vector3.new(554, 404, 0), CONFIG.Colors.Outline, 1)
        DrawingImmediate.FilledRectangle(Vector3.new(winPos.X, winPos.Y, 0), Vector3.new(550, 400, 0), CONFIG.Colors.Background, 1)
        DrawingImmediate.FilledRectangle(Vector3.new(winPos.X, winPos.Y, 0), Vector3.new(130, 400, 0), CONFIG.Colors.Panel, 1)
        DrawingImmediate.FilledRectangle(Vector3.new(winPos.X, winPos.Y, 0), Vector3.new(550, 2, 0), CONFIG.Colors.Accent, 1)
        DrawingImmediate.OutlinedText(Vector3.new(winPos.X + 20, winPos.Y + 20, 0), 24, CONFIG.Colors.Text, 1, "wabi sabi", false, nil)

        -- draw tabs
        local tabY = winPos.Y + 80
        for i, tab in ipairs(Interface.State.Tabs) do
            local tabPos = Vector3.new(winPos.X + 20, tabY + ((i-1) * 30), 0)
            local isHoverTab = (mousePos.X >= tabPos.X and mousePos.X <= tabPos.X + 100 and mousePos.Y >= tabPos.Y and mousePos.Y <= tabPos.Y + 20)
            local textColor = CONFIG.Colors.TextDim
            
            if tab == Interface.State.ActiveTab then 
                textColor = CONFIG.Colors.Accent
            elseif isHoverTab and clicked then
                Interface.State.ActiveTab = tab
                textColor = CONFIG.Colors.Accent
            end
            
            DrawingImmediate.OutlinedText(tabPos, 18, textColor, 1, tab.Name, false, nil)
        end

        -- drawitems
        local itemX, itemY = winPos.X + 150, winPos.Y + 20
        if Interface.State.ActiveTab then
            for _, item in ipairs(Interface.State.ActiveTab.Items) do
                if item.Type == "Toggle" then
                    DrawingImmediate.FilledRectangle(Vector3.new(itemX, itemY, 0), Vector3.new(14, 14, 0), CONFIG.Colors.Panel, 1)
                    
                    if Interface.State.Flags[item.Flag] then
                        DrawingImmediate.FilledRectangle(Vector3.new(itemX + 2, itemY + 2, 0), Vector3.new(10, 10, 0), CONFIG.Colors.Accent, 1)
                    end
                    
                    DrawingImmediate.OutlinedText(Vector3.new(itemX + 25, itemY - 2, 0), 16, CONFIG.Colors.Text, 1, item.Name, false, nil)
                    
                    local isHoverToggle = (mousePos.X >= itemX and mousePos.X <= itemX + 14 and mousePos.Y >= itemY and mousePos.Y <= itemY + 14)
                    if isHoverToggle and clicked then
                        Interface.State.Flags[item.Flag] = not Interface.State.Flags[item.Flag]
                        if item.Callback then item.Callback(Interface.State.Flags[item.Flag]) end
                    end
                    itemY = itemY + 30

                elseif item.Type == "Slider" then
                    DrawingImmediate.OutlinedText(Vector3.new(itemX, itemY - 18, 0), 16, CONFIG.Colors.Text, 1, item.Name .. ": " .. tostring(item.Value), false, nil)
                    DrawingImmediate.FilledRectangle(Vector3.new(itemX, itemY, 0), Vector3.new(150, 4, 0), CONFIG.Colors.Panel, 1)
                    
                    local percent = math.clamp((item.Value - item.Min) / (item.Max - item.Min), 0, 1)
                    DrawingImmediate.FilledRectangle(Vector3.new(itemX, itemY, 0), Vector3.new(150 * percent, 4, 0), CONFIG.Colors.Accent, 1)
                    
                    local sliderClickArea = (mousePos.X >= itemX and mousePos.X <= itemX + 150 and mousePos.Y >= itemY - 5 and mousePos.Y <= itemY + 10)
                    
                    if sliderClickArea and clicked then 
                        item.IsDragging = true 
                    end
                    
                    if item.IsDragging and held then
                        local relativeX = math.clamp(mousePos.X - itemX, 0, 150)
                        local newPercent = relativeX / 150
                        local newValue = math.floor(item.Min + (item.Max - item.Min) * newPercent)
                        
                        if newValue ~= item.Value then
                            item.Value = newValue
                            Interface.State.Flags[item.Flag] = newValue
                            if item.Callback then item.Callback(newValue) end
                        end
                    elseif not held then
                        item.IsDragging = false
                    end
                    itemY = itemY + 40
                end
            end
        end
    end
end

-- render
local RenderSystem = {}
do
    RenderSystem.Data = {
        Prediction = { Active = false, Position = Vector3.new(0, 0, 0) }, 
        Tracer = { Active = false, Start = Vector3.new(0, 0, 0), Velocity = Vector3.new(0, 0, 0), Accel = 0, Time = 0 },
        ESP = {} -- Array of { HeadPos, LookVec }
    }

    function RenderSystem.UpdateESPData()
        if not Interface.State.Flags["esp_enabled"] then
            RenderSystem.Data.ESP = {}
            return
        end

        local newData = {}
        local localPlayer = Players.LocalPlayer
        local localTeam = nil
        if localPlayer and localPlayer.Character then
            localTeam = localPlayer.Character:GetAttribute("JerseyTeam")
        end

        for _, player in ipairs(Players:GetChildren()) do
            if player ~= localPlayer and player.ClassName == "Player" then
                local character = player.Character
                if character then
                    local playerTeam = character:GetAttribute("JerseyTeam")
                    local isEnemy = (not localTeam) or (not playerTeam) or (localTeam ~= playerTeam)

                    if isEnemy then
                        local head = character:FindFirstChild("Head")
                        if head then
                            -- Use memory reading to get accurate look vector
                            local lookVec = Memory.GetLookVectorFromHead(head)
                            if lookVec then
                                table.insert(newData, {
                                    HeadPos = head.Position,
                                    LookVec = lookVec
                                })
                            end
                        end
                    end
                end
            end
        end
        RenderSystem.Data.ESP = newData
    end

    function RenderSystem.DrawRing(centerPos)
        local segments = 32
        local radius = 5
        for i = 1, segments do
            local a1 = (math.pi * 2 / segments) * (i - 1)
            local a2 = (math.pi * 2 / segments) * i
            
            local off1 = Vector3.new(math.cos(a1) * radius, 0, math.sin(a1) * radius)
            local off2 = Vector3.new(math.cos(a2) * radius, 0, math.sin(a2) * radius)
            
            local p1, vis1 = Screen.WorldToScreen(centerPos + off1)
            local p2, vis2 = Screen.WorldToScreen(centerPos + off2)
            
            if vis1 and vis2 then
                DrawingImmediate.Line(p1, p2, CONFIG.Colors.Accent, 1, 1, 2)
            end
        end
    end

    function RenderSystem.DrawTracer(startPos, velocity, accel, totalTime)
        local segments = 20
        local timeStep = totalTime / segments
        local currentPos = startPos
        local timeAccumulator = 0

        for i = 1, segments do
            timeAccumulator = timeAccumulator + timeStep
            
            -- Project Physics: P = P0 + vt + 0.5at^2
            local x = startPos.X + (velocity.X * timeAccumulator)
            local y = startPos.Y + (velocity.Y * timeAccumulator) + (0.5 * accel * timeAccumulator * timeAccumulator)
            local z = startPos.Z + (velocity.Z * timeAccumulator)
            
            local nextPos = Vector3.new(x, y, z)
            
            local p1, vis1 = Screen.WorldToScreen(currentPos)
            local p2, vis2 = Screen.WorldToScreen(nextPos)
            
            if vis1 and vis2 then
                DrawingImmediate.Line(p1, p2, CONFIG.Colors.TextDim, 0.8, 1, 1)
            end
            
            currentPos = nextPos
        end
    end

    function RenderSystem.DrawESP()
        local length = Interface.State.Flags["esp_len"] or 15
        
        for _, data in ipairs(RenderSystem.Data.ESP) do
            local startPos = data.HeadPos
            local endPos = startPos + (data.LookVec * length)
            
            local s1, v1 = Screen.WorldToScreen(startPos)
            local s2, v2 = Screen.WorldToScreen(endPos)
            
            if v1 and v2 then
                DrawingImmediate.Line(s1, s2, CONFIG.Colors.Text, 1, 1, 1.5)
            end
        end
    end

    function RenderSystem.OnRender()
        -- Draw UI first (or last depending on layer preference, last = on top)
        Interface.Draw()

        -- Draw Prediction Ring
        if RenderSystem.Data.Prediction.Active then
            RenderSystem.DrawRing(RenderSystem.Data.Prediction.Position)
        end

        -- Draw Projectile Tracer
        if RenderSystem.Data.Tracer.Active then
            local t = RenderSystem.Data.Tracer
            RenderSystem.DrawTracer(t.Start, t.Velocity, t.Accel, t.Time)
        end

        -- Draw ESP
        if Interface.State.Flags["esp_enabled"] then
            RenderSystem.DrawESP()
        end
    end
end

-- init

-- setup
local TabRage = Interface.CreateTab("Rage")
Interface.AddToggle(TabRage, "Hitbox Expander", "hb_enabled", true)
Interface.AddSlider(TabRage, "Hitbox Size", "hb_size", 1, 20, 5)

local TabVisuals = Interface.CreateTab("Visuals")
Interface.AddToggle(TabVisuals, "Predict Ball", "pred_enabled", true)
Interface.AddToggle(TabVisuals, "ESP Enabled", "esp_enabled", true)
Interface.AddSlider(TabVisuals, "Tracer Length", "esp_len", 5, 50, 15)

print("WABI SABI BBL LOADED")

-- looooooooooooops
-- hbitbox expansion
task.spawn(function()
    while true do
        if Interface.State.Flags["hb_enabled"] then
            GameLogic.ResizeBalls(Interface.State.Flags["hb_size"] or 5)
        end
        task.wait(0.5)
    end
end)

-- physics and logic 
task.spawn(function()
    while true do
        if Interface.State.Flags["pred_enabled"] then
            local ball = GameLogic.FindActiveBall()
            if ball then
                -- ground heigh using the shadow
                local shadowPos = Vector3.new(ball.Position.X, 0, ball.Position.Z)
                local shadow = ball:FindFirstChild("Shadow") or (ball.Parent and ball.Parent:FindFirstChild("Shadow"))
                
                if shadow then
                    shadowPos = shadow.Position
                end

                local landPos, timeToLand = Physics.PredictLanding(os.clock(), ball.Position, shadowPos.Y)
                
                if landPos then
                    RenderSystem.Data.Prediction.Active = true
                    RenderSystem.Data.Prediction.Position = landPos
                    
                    RenderSystem.Data.Tracer.Active = true
                    RenderSystem.Data.Tracer.Start = ball.Position
                    RenderSystem.Data.Tracer.Velocity = Physics.State.SmoothVelocity
                    RenderSystem.Data.Tracer.Accel = Physics.State.SmoothAccelY
                    RenderSystem.Data.Tracer.Time = timeToLand
                else
                    RenderSystem.Data.Prediction.Active = false
                    RenderSystem.Data.Tracer.Active = false
                end
            else
                Physics.Reset()
                RenderSystem.Data.Prediction.Active = false
                RenderSystem.Data.Tracer.Active = false
            end
        else
            RenderSystem.Data.Prediction.Active = false
            RenderSystem.Data.Tracer.Active = false
        end

        pcall(RenderSystem.UpdateESPData)
        
        task.wait()
    end
end)

-- render
RunService.Render:Connect(RenderSystem.OnRender)