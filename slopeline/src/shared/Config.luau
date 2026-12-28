--!strict
-- Every number that changes how the game feels or pays out lives here.
-- Units: studs, seconds, radians.

local Config = {}

Config.Ride = {
	-- Forces
	Gravity = 78, -- arcade gravity used by the ride model (not workspace.Gravity)
	AirGravity = 58, -- lighter in the air, for hang time you can use
	StickAccel = 125, -- how hard the board hugs crests; higher means less accidental air
	RollingResistance = 2.2,
	AirDrag = 0.00108, -- multiplied by speed squared
	TuckDragMultiplier = 0.62,
	DraftDragMultiplier = 0.8, -- sitting in another rider's slipstream
	PushAccel = 20,
	PushFadeSpeed = 48, -- pushing stops helping at this speed
	BrakeDecel = 46,
	MaxSpeed = 152, -- hard cap, also the base of the server's speed envelope

	-- Steering
	SteerSmoothing = 8.5,
	YawRateLow = 2.5, -- at walking pace
	YawRateHigh = 0.92, -- at HighSpeed and above
	HighSpeed = 115,
	TuckSteerMultiplier = 0.72,
	BrakeSteerMultiplier = 1.35, -- braking tightens the line: a controlled slide
	MaxLean = math.rad(27),

	-- Air
	JumpImpulse = 27,
	JumpBuffer = 0.14,
	CoyoteTime = 0.1,
	AirYawRate = 0.9,
	AirStrafe = 20,

	-- Landing
	SketchyImpact = 58, -- speed into the surface that costs you some pace
	BailImpact = 104,
	SketchyKeep = 0.86,
	TrickSaveFraction = 0.72, -- land a trick this far through and you just hold on

	-- Contact
	RiderHalfWidth = 1.7,
	WallBailSpeed = 46, -- speed INTO the barrier, not along it
	WallScrape = 0.55,
	BoostAccel = 62,
	BoostTime = 0.9,

	-- Recovery
	BailTime = 1.15,
	ResetCooldown = 2,

	-- Fixed simulation rate; the ride feels the same at 30 and 144 fps
	Step = 1 / 120,
	MaxCatchUp = 0.1,
}

-- Surface feel. Grip is how fast sideways slip is killed; roll scales rolling resistance.
Config.Surfaces = {
	Asphalt = { grip = 9, roll = 1, sound = 1 },
	Wood = { grip = 8, roll = 1.25, sound = 0.82 },
	Ice = { grip = 2.4, roll = 0.35, sound = 1.35 },
	Metal = { grip = 7, roll = 0.8, sound = 1.18 },
	Dirt = { grip = 6, roll = 2.4, sound = 0.7 },
}

Config.Race = {
	MaxRiders = 12,
	LobbySeconds = 15,
	CountdownSeconds = 4, -- three beats plus a moment to look at the road
	IntroSeconds = 3.6, -- the walk along the grid before a race with company
	CourseTimeout = 420,
	GraceAfterFirstFinish = 60,
	TrackHz = 20,
	StandingsHz = 5,
	SpeedTolerance = 1.35,
	OffTrackSeconds = 3,
}

Config.Rewards = {
	FinishBolts = 40,
	FirstClearBolts = 120,
	PersonalBestBolts = 30,
	PlaceBolts = { 40, 25, 15 }, -- only with two or more riders
	BoltsPerPickup = 2,
	TrickScorePerBolt = 200,
	TrickBoltsCap = 40,
	FinishXp = 60,
	FirstClearXp = 120,
	PersonalBestXp = 40,
	MaxBolts = 9_999_999,
}

Config.Data = {
	StoreName = "Slopeline_Profiles_v1",
	TimesPrefix = "Slopeline_Times_v1_",
	AutosaveSeconds = 90,
	LockStaleSeconds = 240,
	LeaderboardRefresh = 90,
}

Config.StudsToKmh = 1.0 -- 100 studs/s reads as 100 km/h; close to true scale and easy to tune
Config.KmhToMph = 0.6214

return Config
