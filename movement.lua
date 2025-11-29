-- get local player and character
local player = game.Players.LocalPlayer
local char = player.Character or player.CharacterAdded:Wait()
local hum = char:WaitForChild("Humanoid")
local rootPart = char:WaitForChild("HumanoidRootPart")

-- services
local TS = game:GetService("TweenService")
local RS = game:GetService("RunService")
local UIS = game:GetService("UserInputService")

-- tween info
local TI = TweenInfo.new(0.3, Enum.EasingStyle.Cubic, Enum.EasingDirection.InOut)

-- connections and state flags
local renderConnection = nil
local shiftLockEnabled = false
local animationdelay = 0.2

local canSprint = true
local isSprinting = false
local sprintCooldown = false
local sprintRenderConnection = nil
local wasSprintingBeforeShiftlock = false
local isInAir = false
local isLanded = false
local wasSprintingBeforeJump = false
local rollCooldown = false
local slideCooldown = false
local hasRolledInAir = false
local jumpHeight = 0
local lastPositionY = rootPart.Position.Y
local canSlide = true
local isSliding = false

local rollCollisionCheck = nil
local minLandingHeightForStun = 12

-- track movement keys
local activekeys = {
	W = false,
	A = false,
	S = false,
	D = false,
	Q = false
}

-- set custom mouse cursor
UIS.MouseIcon = "rbxassetid://68308749"

-- remote events for VFX and sounds
local landingVfxEvent = game.ReplicatedStorage.Events.landingVfxEvent
local soundEvent = game.ReplicatedStorage.Events.SoundEvent
local trailVfxEvent = game.ReplicatedStorage.Events.trailVfxEvent

-- load animations
local frontWalkAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.FrontWalkAnim)
local backWalkAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.BackWalkAnim)
local leftWalkAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.LeftWalkAnim)
local rightWalkAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.RightWalkAnim)
local sprintAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.SprintAnim)
local landAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.LandAnim)
local slideAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.SlideAnim)

-- roll animations
local frontRollAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.FrontRoll)
local backRollAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.BackRoll)
local rightRollAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.RightRoll)
local leftRollAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.LeftRoll)

-- loop walk/sprint animations
frontWalkAnimation.Looped = true
backWalkAnimation.Looped = true
leftWalkAnimation.Looped = true
rightWalkAnimation.Looped = true
sprintAnimation.Looped = true

-- rotate character to match camera forward
local function rotateCharacterToCamera()
	local character = player.Character
	local camera = workspace.CurrentCamera
	local rootPart = character:FindFirstChild("HumanoidRootPart")

	if rootPart then 
		local lookVector = camera.CFrame.LookVector
		local flatLookVector = Vector3.new(lookVector.X, 0, lookVector.Z).Unit
		local targetCFrame = CFrame.new(rootPart.Position, rootPart.Position + flatLookVector)
		rootPart.CFrame = targetCFrame
	end
end

-- stop all animations
local function stopAllAnimations()
	frontWalkAnimation:Stop()
	backWalkAnimation:Stop()
	leftWalkAnimation:Stop()
	rightWalkAnimation:Stop()
	sprintAnimation:Stop()
	frontRollAnimation:Stop()
	backRollAnimation:Stop()
	leftRollAnimation:Stop()
	rightRollAnimation:Stop()
	if slideAnimation then
		slideAnimation:Stop()
	end
end

-- stop only walking animations
local function stopWalkAnimations()
	frontWalkAnimation:Stop()
	backWalkAnimation:Stop()
	leftWalkAnimation:Stop()
	rightWalkAnimation:Stop()
end

-- stop only roll animations
local function stopRollAnimations()
	frontRollAnimation:Stop()
	backRollAnimation:Stop()
	leftRollAnimation:Stop()
	rightRollAnimation:Stop()
end

-- update walking animations based on keys
local function updateMovementAnimations()
	if isSprinting or isSliding then return end

	stopWalkAnimations()

	if activekeys.W and not activekeys.S then
		frontWalkAnimation:Play(animationdelay)
	end
	if activekeys.S and not activekeys.W then
		backWalkAnimation:Play(animationdelay)
	end
	if activekeys.A and not activekeys.D then
		leftWalkAnimation:Play(animationdelay)
	end
	if activekeys.D and not activekeys.A then
		rightWalkAnimation:Play(animationdelay)
	end

	-- diagonal walking priority
	if (activekeys.W and activekeys.A) or (activekeys.W and activekeys.D) or 
		(activekeys.S and activekeys.A) or (activekeys.S and activekeys.D) then
		if activekeys.W then
			frontWalkAnimation:Play(animationdelay)
		elseif activekeys.S then
			backWalkAnimation:Play(animationdelay)
		end
	end
end

-- check for obstacles when rolling
local function checkRollCollision(startPos, endPos)
	local raycastParams = RaycastParams.new()
	raycastParams.FilterType = Enum.RaycastFilterType.Blacklist
	raycastParams.FilterDescendantsInstances = {char}
	raycastParams.IgnoreWater = true

	local direction = (endPos - startPos)
	local distance = direction.Magnitude
	direction = direction.Unit

	local raycastResult = workspace:Raycast(startPos, direction * distance, raycastParams)

	if raycastResult then
		local hitDistance = (raycastResult.Position - startPos).Magnitude
		if hitDistance < 8 then 
			return raycastResult.Position - (direction * 2) 
		end
	end

	return endPos 
end

-- perform slide move
local function performSlide()
	if slideCooldown then return end
	if not canSlide or isInAir or not activekeys.W or isSliding or rollCooldown then return end

	hum.WalkSpeed = 0
	canSprint = false
	slideCooldown = true
	canSlide = false
	isSliding = true

	stopAllAnimations()
	slideAnimation:Play()
	soundEvent:FireServer("SlideSound")

	local slideStart = tick()
	local slideDuration = 0.8
	local slidePower = 80
	local slideDirection = char.HumanoidRootPart.CFrame.LookVector

	trailVfxEvent:FireServer(slideDuration)

	-- create BodyVelocity to push player
	local slideForce = Instance.new("BodyVelocity")
	slideForce.Velocity = slideDirection * slidePower
	slideForce.MaxForce = Vector3.new(10000, 0, 10000)
	slideForce.P = 5000
	slideForce.Parent = char.HumanoidRootPart

	-- update slide force over time
	local slideConnection = RS.Heartbeat:Connect(function()
		if not isSliding then
			slideConnection:Disconnect()
			return
		end

		local elapsed = tick() - slideStart
		if elapsed >= slideDuration then
			slideConnection:Disconnect()
			return
		end

		local progress = elapsed / slideDuration
		slideForce.Velocity = slideDirection * slidePower * (1 - progress)
	end)

	-- wait for slide duration
	task.wait(slideDuration)

	slideConnection:Disconnect()
	if slideForce then
		slideForce:Destroy()
	end

	slideAnimation:Stop()

	hum.WalkSpeed = 16
	canSlide = true
	canSprint = true
	isSliding = false

	-- reset cooldown
	task.delay(0.5, function()
		slideCooldown = false
	end)

	-- resume previous movement animation
	if isSprinting then
		sprintAnimation:Play()
	elseif activekeys.W or activekeys.A or activekeys.S or activekeys.D then
		updateMovementAnimations()
	end
end

-- tween camera offset for shift lock
local function tweenOffset(bool)
	local humanoid = char:WaitForChild("Humanoid")

	if bool then
		UIS.MouseBehavior = Enum.MouseBehavior.LockCenter
		UIS.MouseIcon = "rbxassetid://16481167971"

		local TG = {CameraOffset = Vector3.new(2,0,0)}
		local tween = TS:Create(humanoid, TI, TG)
		tween:Play()

		if renderConnection then renderConnection:Disconnect() end
		renderConnection = RS.RenderStepped:Connect(rotateCharacterToCamera)
	else
		UIS.MouseBehavior = Enum.MouseBehavior.Default
		UIS.MouseIcon = "rbxassetid://68308749"

		local TG = {CameraOffset = Vector3.new(0,0,0)}
		local tween = TS:Create(humanoid, TI, TG)
		tween:Play()

		if renderConnection then
			renderConnection:Disconnect()
			renderConnection = nil
		end

		stopWalkAnimations()
	end
end

-- camera bobbing while sprinting
local function cameraBobbing(bool)
	if sprintRenderConnection then
		sprintRenderConnection:Disconnect()
		sprintRenderConnection = nil
	end

	if bool and isSprinting then
		sprintRenderConnection = RS.RenderStepped:Connect(function()
			local CT = tick()

			if hum.MoveDirection.Magnitude > 0 then
				local BobbleX = math.cos(CT * 10) * 0.35
				local BobbleY = math.abs(math.sin(CT * 10)) * 0.35
				local Bobble = Vector3.new(BobbleX + (shiftLockEnabled and 2 or 0), BobbleY, 0.35)
				hum.CameraOffset = hum.CameraOffset:Lerp(Bobble, 0.35)
			else
				hum.CameraOffset = Vector3.new(shiftLockEnabled and 2 or 0, 0, 0)
			end
		end)
	else
		hum.CameraOffset = Vector3.new(shiftLockEnabled and 2 or 0, 0, 0)
	end
end

-- start sprint
local function beginSprinting()
	if not canSprint or isSprinting or sprintCooldown or isInAir or isSliding then return end

	isSprinting = true
	hum.WalkSpeed = 25

	stopWalkAnimations()
	sprintAnimation:Play()
	cameraBobbing(true)
end

-- stop sprint
local function stopSprinting()
	if not isSprinting then return end

	isSprinting = false
	hum.WalkSpeed = 16
	sprintAnimation:Stop()
	cameraBobbing(false)

	if activekeys.W or activekeys.A or activekeys.S or activekeys.D then
		updateMovementAnimations()
	end
end

-- resume sprint after landing
local function resumeSprinting()
	if wasSprintingBeforeJump and not isInAir then
		beginSprinting()
	else
		cameraBobbing(false)
		sprintAnimation:Stop()
		hum.WalkSpeed = 16

		if activekeys.W or activekeys.A or activekeys.S or activekeys.D then
			updateMovementAnimations()
		end
	end
end

-- called when player lands
local function landed()
	cameraBobbing(false)

	-- big fall
	if jumpHeight >= minLandingHeightForStun then
		soundEvent:FireServer("LandingSound")
		landingVfxEvent:FireServer()

		if landAnimation then
			landAnimation:Play()
		end

		hum.WalkSpeed = 5
		hum.JumpPower = 0

		-- wait for landing animation
		task.spawn(function()
			if landAnimation then
				landAnimation.Ended:Wait()
			else
				task.wait(0.5)
			end
			hum.JumpPower = 50
			task.wait(0.1)
			resumeSprinting()
			hasRolledInAir = false
		end)
	else
		task.spawn(function()
			task.wait(0.1) 
			resumeSprinting()
			hasRolledInAir = false
		end)
	end
end

-- perform roll
local function performRoll()
	if rollCooldown or isSliding then return end

	activekeys.Q = true
	trailVfxEvent:FireServer(0.5)

	local rollTI = TweenInfo.new(0.3, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut)

	stopAllAnimations()

	soundEvent:FireServer("RollSound")
	if isInAir then
		hasRolledInAir = true
	end

	local startPosition = rootPart.Position
	local targetPosition
	local rollDirection

	if activekeys.W then
		rollDirection = rootPart.CFrame.LookVector
		targetPosition = startPosition + rollDirection * 12
	elseif activekeys.S then
		rollDirection = -rootPart.CFrame.LookVector
		targetPosition = startPosition + rollDirection * 12
	elseif activekeys.A then
		rollDirection = -rootPart.CFrame.RightVector
		targetPosition = startPosition + rollDirection * 12
	elseif activekeys.D then
		rollDirection = rootPart.CFrame.RightVector
		targetPosition = startPosition + rollDirection * 12
	else
		rollDirection = rootPart.CFrame.LookVector
		targetPosition = startPosition + rollDirection * 12
	end

	local safeTargetPosition = checkRollCollision(startPosition, targetPosition)

	if activekeys.W then
		frontRollAnimation:Play()
	elseif activekeys.S then
		backRollAnimation:Play()
	elseif activekeys.A then
		leftRollAnimation:Play()
	elseif activekeys.D then
		rightRollAnimation:Play()
	else
		frontRollAnimation:Play()
	end

	rollCooldown = true

	local tween = TS:Create(rootPart, rollTI, {CFrame = CFrame.new(safeTargetPosition, safeTargetPosition + rollDirection)})
	tween:Play()

	if rollCollisionCheck then
		rollCollisionCheck:Disconnect()
	end

	rollCollisionCheck = RS.Heartbeat:Connect(function()
		local velocity = rootPart.AssemblyLinearVelocity.Magnitude
		if velocity < 1 then 
			tween:Cancel()
			rollCollisionCheck:Disconnect()
		end
	end)

	task.delay(0.8, function()
		if rollCollisionCheck then
			rollCollisionCheck:Disconnect()
			rollCollisionCheck = nil
		end

		rollCooldown = false
		activekeys.Q = false
		stopRollAnimations()

		if not isInAir then
			if isSprinting then
				sprintAnimation:Play()
			elseif activekeys.W or activekeys.A or activekeys.S or activekeys.D then
				updateMovementAnimations()
			end
		end
	end)
end

-- track jump height
RS.Heartbeat:Connect(function()
	if isInAir then
		local currentY = rootPart.Position.Y
		if currentY > lastPositionY then
			jumpHeight = math.max(jumpHeight, currentY - lastPositionY)
		end
		lastPositionY = currentY
	end
end)

-- handle humanoid state changes
hum.StateChanged:Connect(function(newState, oldState)
	if newState == Enum.HumanoidStateType.Jumping then
		isInAir = true
		isLanded = false
		hasRolledInAir = false
		jumpHeight = 0
		lastPositionY = rootPart.Position.Y
		wasSprintingBeforeJump = isSprinting
		if isSprinting then
			stopSprinting()
		end

		-- stop walking/sprint animations
		for i, v in pairs(hum:GetPlayingAnimationTracks()) do
			if v.Animation == frontWalkAnimation.Animation or 
				v.Animation == backWalkAnimation.Animation or 
				v.Animation == rightWalkAnimation.Animation or 
				v.Animation == leftWalkAnimation.Animation or 
				v.Animation == sprintAnimation.Animation then
				v:Stop()
			end
		end

	elseif newState == Enum.HumanoidStateType.Freefall then
		isInAir = true
		isLanded = false
	elseif newState == Enum.HumanoidStateType.Landed then
		isInAir = false
		isLanded = true
		landed()
	end
end)

-- double tap tracking for sprint
local lastWPressed = 0
local lastSPressed = 0
local lastAPressed = 0
local lastDPressed = 0
local doubleTapThreshold = 0.3

-- input began
UIS.InputBegan:Connect(function(input, gp)
	if gp then return end

	-- shift lock toggle
	if input.KeyCode == Enum.KeyCode.LeftShift then
		wasSprintingBeforeShiftlock = isSprinting

		if isSprinting then
			stopSprinting()
		end

		shiftLockEnabled = not shiftLockEnabled
		tweenOffset(shiftLockEnabled)

		if not shiftLockEnabled and wasSprintingBeforeShiftlock then
			task.wait(0.1)
			beginSprinting()
		end
	end

	-- start sprint
	if input.KeyCode == Enum.KeyCode.LeftControl and canSprint and not isSprinting and not isInAir and not isSliding and not rollCooldown then
		beginSprinting()
		sprintCooldown = true
		task.delay(0.5, function()
			sprintCooldown = false
		end)
	end

	-- slide
	if input.KeyCode == Enum.KeyCode.LeftControl and activekeys.W and not isInAir and not slideCooldown and canSlide and not rollCooldown then
		performSlide()
	end

	-- roll
	if input.KeyCode == Enum.KeyCode.Q and not rollCooldown and not isSliding then
		performRoll()
	end

	-- movement key pressed
	if input.KeyCode == Enum.KeyCode.W then
		local currentTime = tick()
		if currentTime - lastWPressed <= doubleTapThreshold and canSprint and not isSprinting and not isInAir and not isSliding then
			beginSprinting()
			sprintCooldown = true
			task.delay(0.5, function()
				sprintCooldown = false
			end)
		end
		lastWPressed = currentTime
		activekeys.W = true
		if not isSprinting and not isInAir and not rollCooldown and not isSliding then
			updateMovementAnimations()
		end

	elseif input.KeyCode == Enum.KeyCode.S then
		local currentTime = tick()
		if currentTime - lastSPressed <= doubleTapThreshold and canSprint and not isSprinting and not isInAir and not isSliding then
			beginSprinting()
			sprintCooldown = true
			task.delay(0.5, function()
				sprintCooldown = false
			end)
		end
		lastSPressed = currentTime
		activekeys.S = true
		if not isSprinting and not isInAir and not rollCooldown and not isSliding then
			updateMovementAnimations()
		end

	elseif input.KeyCode == Enum.KeyCode.A then
		local currentTime = tick()
		if currentTime - lastAPressed <= doubleTapThreshold and canSprint and not isSprinting and not isInAir and not isSliding then
			beginSprinting()
			sprintCooldown = true
			task.delay(0.5, function()
				sprintCooldown = false
			end)
		end
		lastAPressed = currentTime
		activekeys.A = true
		if not isSprinting and not isInAir and not rollCooldown and not isSliding then
			updateMovementAnimations()
		end

	elseif input.KeyCode == Enum.KeyCode.D then
		local currentTime = tick()
		if currentTime - lastDPressed <= doubleTapThreshold and canSprint and not isSprinting and not isInAir and not isSliding then
			beginSprinting()
			sprintCooldown = true
			task.delay(0.5, function()
				sprintCooldown = false
			end)
		end
		lastDPressed = currentTime
		activekeys.D = true
		if not isSprinting and not isInAir and not rollCooldown and not isSliding then
			updateMovementAnimations()
		end
	end
end)

-- input ended
UIS.InputEnded:Connect(function(input, gp)
	if gp then return end

	-- stop sprint on control release
	if input.KeyCode == Enum.KeyCode.LeftControl and isSprinting then
		stopSprinting()
	end

	-- movement key released
	if input.KeyCode == Enum.KeyCode.W then 
		activekeys.W = false
		if isSprinting then
			stopSprinting()
		elseif not isInAir and not rollCooldown and not isSliding then
			updateMovementAnimations()
		end
	elseif input.KeyCode == Enum.KeyCode.S then
		activekeys.S = false
		if isSprinting then
			stopSprinting()
		elseif not isInAir and not rollCooldown and not isSliding then
			updateMovementAnimations()
		end
	elseif input.KeyCode == Enum.KeyCode.A then
		activekeys.A = false
		if isSprinting then
			stopSprinting()
		elseif not isInAir and not rollCooldown and not isSliding then
			updateMovementAnimations()
		end
	elseif input.KeyCode == Enum.KeyCode.D then
		activekeys.D = false
		if isSprinting then
			stopSprinting()
		elseif not isInAir and not rollCooldown and not isSliding then
			updateMovementAnimations()
		end
	end
end)

-- stop sprint if no movement key pressed
RS.Heartbeat:Connect(function()
	if isSprinting and not isInAir and not rollCooldown and not isSliding then
		local anyMovementKeyPressed = activekeys.W or activekeys.A or activekeys.S or activekeys.D
		if not anyMovementKeyPressed then
			stopSprinting()
		end
	end
end)

-- handle character respawn
player.CharacterAdded:Connect(function(character)
	char = character
	hum = char:WaitForChild("Humanoid")
	rootPart = char:WaitForChild("HumanoidRootPart")

	frontWalkAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.FrontWalkAnim)
	backWalkAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.BackWalkAnim)
	leftWalkAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.LeftWalkAnim)
	rightWalkAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.RightWalkAnim)
	sprintAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.SprintAnim)
	landAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.LandAnim)
	slideAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.SlideAnim)
	frontRollAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.FrontRoll)
	backRollAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.BackRoll)
	rightRollAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.RightRoll)
	leftRollAnimation = hum:LoadAnimation(game.ReplicatedStorage.animations.LeftRoll)

	frontWalkAnimation.Looped = true
	backWalkAnimation.Looped = true
	leftWalkAnimation.Looped = true
	rightWalkAnimation.Looped = true
	sprintAnimation.Looped = true

	isSprinting = false
	isInAir = false
	isLanded = false
	wasSprintingBeforeJump = false
	rollCooldown = false
	slideCooldown = false
	hasRolledInAir = false
	isSliding = false
	canSlide = true
	jumpHeight = 0
	lastPositionY = rootPart.Position.Y
	hum.WalkSpeed = 16
	hum.JumpPower = 50
	activekeys = {W = false, A = false, S = false, D = false, Q = false}
	wasSprintingBeforeShiftlock = false

	if sprintRenderConnection then
		sprintRenderConnection:Disconnect()
		sprintRenderConnection = nil
	end

	if shiftLockEnabled then
		tweenOffset(true)
	end
end)

-- cleanup connections when leaving
game:GetService("Players").PlayerRemoving:Connect(function(leavingPlayer)
	if leavingPlayer == player then
		if renderConnection then
			renderConnection:Disconnect()
		end
		if sprintRenderConnection then
			sprintRenderConnection:Disconnect()
		end
		if rollCollisionCheck then
			rollCollisionCheck:Disconnect()
		end
	end
end)
