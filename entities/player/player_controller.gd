extends CharacterBody3D

@export_group("Nodes")
@export var camera_pivot: Marker3D
@export var visual_mesh: Node3D
@export var spring_arm: SpringArm3D

@export_group("UI")
@export var charge_bar_ui: TextureProgressBar 

@export_group("Zoom and camera")
@export_range(0.01, 1.0) var mouse_sensivity = 0.1
@export_range(0.1, 6.0) var joy_sensivity = 5.0 
@export var min_pitch: float = -45.0
@export var max_pitch: float = 20.0
@export var zoom_speed = 0.5
@export var min_zoom = 2.5
@export var max_zoom = 6.0

@export_group("Walking Movement")
@export var walk_speed: float = 6.0
@export var acceleration: float = 40.0 # Qué tan rápido alcanza la velocidad máxima
@export var friction: float = 50.0     # Qué tan rápido frena al soltar las teclas

@export_group("Charged jump")
@export var min_forward_jump: float = 2.0    
@export var max_forward_jump: float = 8.0    
@export var min_upward_jump: float = 4.0     
@export var max_upward_jump: float = 16.0    
@export var max_charge_time: float = 3.0   

@export_group("Wall Interaction")
@export var wall_bounciness: float = 0.6     

@export_group("Surfaces")
@export var ice_acceleration: float = 5.0 # Aceleración muy baja para simular resbalar
@export var ice_friction: float = 2.0     # Fricción muy baja para derrapar al frenar
@export var sticky_multiplier: float = 0.7 

# Internal variables
var is_charging: bool = false
var current_charge: float = 0.0
var was_on_floor: bool = true
var target_zoom: float = 5.0

# Surface states
var on_ice: bool = false
var on_sticky: bool = false

var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")

func _ready() -> void:
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	if not camera_pivot or not visual_mesh or not spring_arm:
		printerr("Missing nodes in inspector.")
	
	if visual_mesh:
		visual_mesh.rotation.y = PI 
		
	if spring_arm:
		target_zoom = spring_arm.spring_length
		
	if charge_bar_ui:
		charge_bar_ui.visible = false
		charge_bar_ui.max_value = 1.0 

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

	# --- 1. DETECCIÓN DE SUPERFICIES ---
	on_ice = false
	on_sticky = false
	if is_on_floor():
		for i in get_slide_collision_count():
			var collision = get_slide_collision(i)
			var collider = collision.get_collider()
			if collider:
				if collider.is_in_group("Ice"):
					on_ice = true
					break 
				elif collider.is_in_group("Sticky"):
					on_sticky = true
					break

	# --- 2. LÓGICA DE ATERRIZAJE ---
	var just_landed = is_on_floor() and not was_on_floor
	if just_landed:
		if on_ice:
			velocity.y = 0 
		else:
			# Al caer en piso normal o pegajoso, cortamos la velocidad drásticamente
			# para mantener la precisión, pero no a cero absoluto para que caminar sea fluido
			velocity.x *= 0.1
			velocity.z *= 0.1
	
	velocity.y -= gravity * delta
	
	# --- 3. MOVIMIENTO AL CAMINAR ---
	_handle_walking(delta)

	# --- 4. SALTO CARGADO ---
	_handle_charged_jump(delta)
	
	var pre_slide_velocity = velocity
	was_on_floor = is_on_floor()
	
	move_and_slide()
	
	# --- 5. REBOTES EN EL AIRE ---
	if is_on_wall() and not is_on_floor():
		var wall_normal = get_wall_normal()
		var bounced_vel = pre_slide_velocity.bounce(wall_normal)
		
		velocity.x = bounced_vel.x * wall_bounciness
		velocity.z = bounced_vel.z * wall_bounciness
		
		_rotate_mesh(velocity)

func _rotate_camera(move_x: float, move_y: float) -> void:
	if camera_pivot and spring_arm:
		camera_pivot.rotate_y(deg_to_rad(-move_x))
		spring_arm.rotation_degrees.x -= move_y
		spring_arm.rotation_degrees.x = clamp(spring_arm.rotation_degrees.x, min_pitch, max_pitch)

func _handle_walking(delta: float) -> void:
	# Solo caminamos si estamos en el suelo y NO estamos cargando un salto
	if is_on_floor():
		if is_charging:
			# Si estamos cargando el salto, la rana se detiene. 
			# Usamos fricción para que frene suavemente si estaba caminando en hielo.
			var current_friction = ice_friction if on_ice else friction
			velocity.x = move_toward(velocity.x, 0, current_friction * delta)
			velocity.z = move_toward(velocity.z, 0, current_friction * delta)
			return

		var input_dir = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
		
		# Ajustes por superficie
		var current_speed = walk_speed
		var current_accel = ice_acceleration if on_ice else acceleration
		var current_friction = ice_friction if on_ice else friction
		
		if on_sticky:
			current_speed *= sticky_multiplier

		if input_dir != Vector2.ZERO:
			# Mover relativo a la cámara
			var forward_dir = camera_pivot.global_transform.basis.z
			forward_dir.y = 0
			forward_dir = forward_dir.normalized()
			
			var right_dir = camera_pivot.global_transform.basis.x
			right_dir.y = 0
			right_dir = right_dir.normalized()
			
			var move_dir = (forward_dir * input_dir.y + right_dir * input_dir.x).normalized()
			
			velocity.x = move_toward(velocity.x, move_dir.x * current_speed, current_accel * delta)
			velocity.z = move_toward(velocity.z, move_dir.z * current_speed, current_accel * delta)
			
			# Rotar visualmente (interpolado para que no sea un giro robótico instantáneo)
			if visual_mesh:
				var target_angle = atan2(velocity.x, velocity.z)
				# 10.0 es la velocidad de giro visual, puedes subirlo si quieres que gire más rápido
				visual_mesh.rotation.y = lerp_angle(visual_mesh.rotation.y, target_angle, 15.0 * delta) 
		else:
			# Frenar cuando no se presionan teclas
			velocity.x = move_toward(velocity.x, 0, current_friction * delta)
			velocity.z = move_toward(velocity.z, 0, current_friction * delta)

func _handle_charged_jump(delta: float) -> void:
	if not is_on_floor():
		is_charging = false
		current_charge = 0.0
		if charge_bar_ui: charge_bar_ui.visible = false
		return

	if Input.is_action_just_pressed("jump"):
		is_charging = true
		current_charge = 0.0
		if charge_bar_ui: 
			charge_bar_ui.visible = true
			charge_bar_ui.value = 0.0

	if Input.is_action_pressed("jump") and is_charging:
		current_charge += delta
		current_charge = clamp(current_charge, 0.0, max_charge_time)
		
		if charge_bar_ui:
			var charge_ratio = current_charge / max_charge_time
			charge_bar_ui.value = charge_ratio

	if Input.is_action_just_released("jump") and is_charging:
		is_charging = false
		if charge_bar_ui: charge_bar_ui.visible = false
		_execute_charged_jump()

func _execute_charged_jump() -> void:
	var charge_ratio = current_charge / max_charge_time
	
	var forward_f = lerp(min_forward_jump, max_forward_jump, charge_ratio)
	var upward_f = lerp(min_upward_jump, max_upward_jump, charge_ratio)
	
	if on_sticky:
		forward_f *= sticky_multiplier
		upward_f *= sticky_multiplier
	
	var jump_dir = -camera_pivot.global_transform.basis.z
	jump_dir.y = 0 
	jump_dir = jump_dir.normalized()
	
	velocity = jump_dir * forward_f
	velocity.y = upward_f
	
	_rotate_mesh(jump_dir)

func _rotate_mesh(direction: Vector3) -> void:
	# Esta función se mantiene para giros instantáneos (como al rebotar o saltar)
	if visual_mesh and (direction.x != 0 or direction.z != 0):
		visual_mesh.rotation.y = atan2(direction.x, direction.z)