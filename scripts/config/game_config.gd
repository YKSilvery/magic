class_name GameConfig
extends Node

# ==============================================================================
# Centralized MVP Prototype Configuration
# All prototype defaults are isolated here for easy tuning.
# ==============================================================================

# --- Pixelation & Camera ---
const RENDER_WIDTH: int = 480
const RENDER_HEIGHT: int = 270
const CAMERA_PITCH_DEG: float = 38.0
const CAMERA_ORTHO_SIZE: float = 16.5
const CAMERA_ROTATE_SPEED: float = 1.8 # rad/s for Q/E
const CAMERA_FOLLOW_SMOOTH: float = 10.0

# --- Movement & Jump ---
const BASE_GROUND_SPEED: float = 4.0 # m/s
const GRAVITY: float = 9.8 # m/s^2
const JUMP_CHARGE_MIN: float = 0.15 # s
const JUMP_CHARGE_MAX: float = 1.0 # s
const JUMP_H_BASE: float = 1.0
const JUMP_H_CHARGE: float = 4.0 # H = 1 + 4q
const JUMP_V_BASE: float = 2.0
const JUMP_V_CHARGE: float = 3.5 # V = 2 + 3.5q
const INTERACT_DISTANCE: float = 1.5 # m
const KILL_PLANE_Y: float = -6.0
const KILL_PLANE_MASS_PENALTY: float = 20.0 # kg
const FALL_DAMAGE_HEIGHT_THRESHOLD: float = 3.2 # m
const FALL_DAMAGE_PER_METER: float = 4.5 # kg per meter beyond threshold

# --- Slime Stats (Merged Weight Limit: infinite volume, max carry mass scales with M) ---
const SLIME_INITIAL_MASS: float = 100.0 # M0 kg
const SLIME_MAX_CARRY_RATIO: float = 0.30 # W_max = 0.30 * M (30 kg at 100 kg mass)
const SLIME_VOLUME_PER_MASS: float = 0.20 # legacy constant kept for compatibility
const SLIME_MIN_MOBILITY: float = 0.15
const SLIME_BASE_RADIUS: float = 0.42 # m at M0
const SLIME_EMERGENCY_REGEN_THRESHOLD: float = 20.0 # kg (6.0 kg carry capacity)
const SLIME_EMERGENCY_REGEN_RATE: float = 0.45 # kg/s very slow recovery below threshold

# --- Fuel & Warp ---
const INITIAL_CORE_FUEL: float = 1.0 # units (not enough to warp)
const FUEL_MASS_PER_UNIT: float = 0.25 # kg
const WARP_BASE_FUEL: float = 3.0 # F = ceil(3 + L / 50)
const WARP_PAYLOAD_DIVISOR: float = 50.0
const SHIP_BASE_MAX_PAYLOAD_KG: float = 65.0 # max cargo + carried + core fuel + extra mass (excludes Slime body mass)
const WARP_COUNTDOWN_SEC: float = 10.0 # uncancelable real game seconds
const DEVICE_MAX_DURABILITY: float = 100.0
const DEVICE_REPAIR_AMOUNT: float = 30.0

# --- Collapse & Clock Presets ---
# Optional accelerated playtest preset
const FAST_STABLE_SEC: float = 180.0
const FAST_COLLAPSE_SEC: float = 90.0
# Author pacing preset (1h stable + 20m collapse)
const AUTHOR_STABLE_SEC: float = 3600.0
const AUTHOR_COLLAPSE_SEC: float = 1200.0

# --- Collapse Damage Rates ---
const COLLAPSE_PLAYER_MASS_DPS: float = 1.0 # kg/s
const COLLAPSE_PLAYER_MOBILITY_MULT: float = 0.8
const COLLAPSE_DURABILITY_DPS: float = 5.0 # dur/s for loose items, cargo, equipped items and devices

# --- Ship Interior Dimensions (centered at world origin) ---
const SHIP_HALF_W: float = 2.5 # 5m x 5m interior
const SHIP_HALF_D: float = 2.5
const SHIP_HEIGHT: float = 3.0
const SHIP_FLOOR_Y: float = 0.0

# Point damage for one unit of instantaneous damage strength (100%).
const DAMAGE_POINTS_PER_FULL_STRENGTH := 100.0

# --- Actor status effects ---
const RECOVERY_FRACTION_PER_SECOND := 0.02
const AGILITY_DECAY_SECONDS := 300.0
const WET_DECAY_SECONDS := 20.0
const MOSS_AGILITY_STRENGTH := 0.125
const JUMP_POTION_AGILITY_STRENGTH := 0.50
const AGILITY_MOVE_MULT := 1.60
const AGILITY_JUMP_H_MULT := 1.60
const AGILITY_JUMP_V_MULT := 1.30

# Resources roll their payout on the finishing hit, independently of their HP.
const PERFECT_SEED_CHANCE := 0.50
const PLANTED_THORN_SEED_CHANCE := 0.50
const PERFECT_BRANCH_CHANCE := 0.075
const HAND_STRIKE_INTERVAL := 0.55
const HARVEST_DROP_MIN := 1
const HARVEST_DROP_MAX := 4

static func roll_harvest_drops() -> int:
	return randi_range(HARVEST_DROP_MIN, HARVEST_DROP_MAX)

static func roll_rock_pebbles() -> int:
	# Half the rocks upgrade their ordinary yield by one, within the normal cap.
	return mini(roll_harvest_drops() + randi_range(0, 1), HARVEST_DROP_MAX)
