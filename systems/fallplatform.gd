extends AnimatableBody3D

@export_group("Configuración de Caída")
@export var fall_delay: float = 1.0       # Tiempo en segundos antes de caer
@export var fall_speed: float = 15.0      # Qué tan rápido cae
@export var respawn_time: float = 3.0     # Tiempo para que la plataforma reaparezca
@export var shake_intensity: float = 0.05 # Cuánto tiembla antes de caer

# Referencias a los nodos hijos
@onready var player_detector: Area3D = $PlayerDetector
@onready var mesh: MeshInstance3D = $MeshInstance3D

# Variables de estado
var is_triggered: bool = false
var is_falling: bool = false
var original_position: Vector3

func _ready() -> void:
	# Guardamos la posición original para poder reaparecerla después
	original_position = global_position
	
	# Conectamos la señal del Area3D por código (así no tienes que hacerlo a mano en el editor)
	player_detector.body_entered.connect(_on_player_entered)

func _physics_process(delta: float) -> void:
	if is_triggered and not is_falling:
		# Efecto de temblor: Movemos la malla visual un poco al azar, 
		# pero mantenemos la colisión quieta para no empujar a la rana.
		mesh.position = Vector3(
			randf_range(-shake_intensity, shake_intensity),
			0,
			randf_range(-shake_intensity, shake_intensity)
		)

	if is_falling:
		# Hacemos que la plataforma caiga
		global_position.y -= fall_speed * delta

func _on_player_entered(body: Node3D) -> void:
	# Verificamos que sea el jugador y que la plataforma no se haya activado ya
	# (Asegúrate de que tu nodo de la rana se llame "Player" o usa grupos)
	if not is_triggered and body.name == "Player":
		is_triggered = true
		
		# Esperamos X segundos (fall_delay)
		await get_tree().create_timer(fall_delay).timeout
		
		# Iniciamos la caída
		fall()

func fall() -> void:
	is_falling = true
	mesh.position = Vector3.ZERO # Centramos la malla de nuevo por si quedó movida por el temblor
	
	# Desactivamos el detector para que no se vuelva a triggear mientras cae
	player_detector.set_deferred("monitoring", false)
	
	# Esperamos a que termine de caer para reaparecerla
	await get_tree().create_timer(respawn_time).timeout
	respawn()

func respawn() -> void:
	is_falling = false
	is_triggered = false
	global_position = original_position
	player_detector.set_deferred("monitoring", true)
