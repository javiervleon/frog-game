extends CharacterBody3D

@export_group("Nodes")
@export var camera_pivot: Marker3D
@export var visual_mesh: Node3D
@export var spring_arm: SpringArm3D

@export_group("UI")
# Reference to your TextureProgressBar node
@export var charge_bar_ui: TextureProgressBar 

@export_group("Zoom and camera")
@export_range(0.01, 1.0) var mouse_sensivity = 0.1
@export_range(0.1, 6.0) var joy_sensivity = 5.0 
@export var min_pitch: float = -45.0
@export var max_pitch: float = 20.0
@export var zoom_speed = 0.5
@export var min_zoom = 2.5
@export var max_zoom = 6.0

@export_group("Basic movement jumps")
@export var hop_forward_force: float = 4.0   
@export var hop_upward_force: float = 3.0    
@export var hop_cooldown: float = 0.4

@export_group("Charged jump")
@export var min_forward_jump: float = 2.0    
@export var max_forward_jump: float = 8.0    
@export var min_upward_jump: float = 4.0     
@export var max_upward_jump: float = 16.0    
@export var max_charge_time: float = 3.0   

@export_group("Wall Interaction")
@export var wall_bounciness: float = 0.6     

# internal variables
var is_charging: bool = false
var current_charge: float = 0.0
var hop_timer: float = 0.0
var was_on_floor: bool = true
var target_zoom: float = 5.0

var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")

func _ready() -> void:
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	if not camera_pivot or not visual_mesh or not spring_arm:
		printerr("Missing nodes in inspector.")
	
	if visual_mesh:
		# the frog is looking forward (to -Z) by default
		visual_mesh.rotation.y = PI 
		
	if spring_arm:
		target_zoom = spring_arm.spring_length
		
	# Ensure the UI bar is hidden when the game starts
	if charge_bar_ui:
		charge_bar_ui.visible = false
		charge_bar_ui.max_value = 1.0 # Force max value to 1.0 just in case

func _unhandled_input(event: InputEvent) -> void:
	if Input.is_action_just_pressed("reset"):
		get_tree().reload_current_scene()
		
	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		_rotate_camera(event.relative.x * mouse_sensivity, event.relative.y * mouse_sensivity)
		
	if Input.is_action_just_pressed("ui_cancel"):
		var mode = Input.MOUSE_MODE_VISIBLE if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
		Input.set_mouse_mode(mode)
		
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP: target_zoom -= zoom_speed
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN: target_zoom += zoom_speed
		target_zoom = clamp(target_zoom, min_zoom, max_zoom)

	if event is InputEventJoypadButton:
		if event.button_index == JOY_BUTTON_RIGHT_STICK and event.pressed:
			var midpoint = (max_zoom + min_zoom) / 2.0
			if target_zoom > midpoint: target_zoom = min_zoom
			else: target_zoom = max_zoom 

func _physics_process(delta: float) -> void:
	var joy_look := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	if joy_look.length() > 0:
		_rotate_camera(joy_look.x * joy_sensivity * 20.0 * delta, joy_look.y * joy_sensivity * 20.0 * delta)

	if spring_arm:
		spring_arm.spring_length = lerp(spring_arm.spring_length, target_zoom, delta * 10.0)

	# Floor sticky logic
	if is_on_floor() and not was_on_floor:
		velocity = Vector3.ZERO 
	
	if not is_on_floor():
		velocity.y -= gravity * delta
	else:
		if not is_charging and hop_timer <= 0:
			velocity.x = 0
			velocity.z = 0

	if hop_timer > 0:
		hop_timer -= delta

	_handle_charged_jump(delta)
	_handle_hops()
	
	# Store velocity BEFORE sliding to calculate the correct bounce vector
	var pre_slide_velocity = velocity
	
	move_and_slide()
	
	# Wall bounce logic (only if in the air)
	if is_on_wall() and not is_on_floor():
		var wall_normal = get_wall_normal()
		# Bounce the original velocity against the wall normal
		var bounced_vel = pre_slide_velocity.bounce(wall_normal)
		
		# Apply the bounce horizontally, keeping gravity's natural arc on Y
		velocity.x = bounced_vel.x * wall_bounciness
		velocity.z = bounced_vel.z * wall_bounciness
		
		# Rotate the frog visually to face the new bounce direction
		_rotate_mesh(velocity)

	was_on_floor = is_on_floor()

func _rotate_camera(move_x: float, move_y: float) -> void:
	if camera_pivot and spring_arm:
		camera_pivot.rotate_y(deg_to_rad(-move_x))
		spring_arm.rotation_degrees.x -= move_y
		spring_arm.rotation_degrees.x = clamp(spring_arm.rotation_degrees.x, min_pitch, max_pitch)

func _handle_hops() -> void:
	if is_on_floor() and not is_charging and hop_timer <= 0:
		# Get both input axes
		var z_input = Input.get_axis("move_back", "move_forward") 
		var x_input = Input.get_axis("move_left", "move_right")
		
		if z_input != 0 or x_input != 0:
			# 1. Get the forward vector of the camera and flatten it
			var forward_dir = -camera_pivot.global_transform.basis.z
			forward_dir.y = 0
			forward_dir = forward_dir.normalized()
			
			# 2. Get the right vector of the camera and flatten it
			var right_dir = camera_pivot.global_transform.basis.x
			right_dir.y = 0
			right_dir = right_dir.normalized()
			
			# 3. Combine them based on the player's input
			var move_dir = (forward_dir * z_input + right_dir * x_input).normalized()
			
			# 4. Apply the hop force
			velocity = move_dir * hop_forward_force
			velocity.y = hop_upward_force
			hop_timer = hop_cooldown
			
			# rotate the frog to face the impulse
			_rotate_mesh(velocity)

func _handle_charged_jump(delta: float) -> void:
	if not is_on_floor():
		is_charging = false
		current_charge = 0.0
		# Hide UI if falling
		if charge_bar_ui: charge_bar_ui.visible = false
		return

	if Input.is_action_just_pressed("jump"):
		is_charging = true
		current_charge = 0.0
		velocity.x = 0
		velocity.z = 0
		# Show and reset UI when starting charge
		if charge_bar_ui: 
			charge_bar_ui.visible = true
			charge_bar_ui.value = 0.0

	if Input.is_action_pressed("jump") and is_charging:
		current_charge += delta
		current_charge = clamp(current_charge, 0.0, max_charge_time)
		
		# Update UI progress bar
		if charge_bar_ui:
			var charge_ratio = current_charge / max_charge_time
			charge_bar_ui.value = charge_ratio

	if Input.is_action_just_released("jump") and is_charging:
		is_charging = false
		# Hide UI when jump is executed
		if charge_bar_ui: charge_bar_ui.visible = false
		_execute_charged_jump()

func _execute_charged_jump() -> void:
	var charge_ratio = current_charge / max_charge_time
	
	var forward_f = lerp(min_forward_jump, max_forward_jump, charge_ratio)
	var upward_f = lerp(min_upward_jump, max_upward_jump, charge_ratio)
	
	# Camera pivot is used for the jump direction
	var jump_dir = -camera_pivot.global_transform.basis.z
	jump_dir.y = 0 # Ignore the camera pitch
	jump_dir = jump_dir.normalized()
	
	velocity = jump_dir * forward_f
	velocity.y = upward_f
	
	# Rotate the frog into the jump direction
	_rotate_mesh(jump_dir)

func _rotate_mesh(direction: Vector3) -> void:
	if visual_mesh and (direction.x != 0 or direction.z != 0):
		# atan2 to calculate the right angle at Y axis
		visual_mesh.rotation.y = atan2(direction.x, direction.z)
