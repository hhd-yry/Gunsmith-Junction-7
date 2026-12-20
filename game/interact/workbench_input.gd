extends RefCounted
## 工作台的拾取与目标几何。上层先选合法槽位，只对该位置进行屏幕命中测试。

const PICK_RADIUS := 17.0
const SNAP_PADDING := 15.0
const BENCH_LAYER := 1
const FRAME_LAYER := 2
const INTERACTION_AREA := Rect2(0, 45, 688, 423)


static func pick(camera: Camera3D, pointer: Vector2, parts: Dictionary) -> Node3D:
	if not INTERACTION_AREA.has_point(pointer):
		return null
	var part := _cast(camera, pointer, BENCH_LAYER)
	if part != null:
		return part
	var nearest: Node3D
	var radius := PICK_RADIUS
	for candidate in parts.values():
		if candidate.collision_layer != BENCH_LAYER:
			continue
		var distance := camera.unproject_position(candidate.global_position).distance_to(pointer)
		if distance < radius:
			radius = distance
			nearest = candidate
	return nearest if nearest != null else _cast(camera, pointer, FRAME_LAYER)


static func _cast(camera: Camera3D, point: Vector2, layer: int) -> Node3D:
	var origin := camera.project_ray_origin(point)
	var end := origin + camera.project_ray_normal(point) * 8.0
	var query := PhysicsRayQueryParameters3D.create(origin, end, layer)
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	return hit.get("collider") as Node3D


static func bounds(camera: Camera3D, target: Node3D, size: Vector3) -> Rect2:
	var rect := Rect2(camera.unproject_position(target.global_position), Vector2.ZERO)
	var box := AABB(-size * 0.5, size)
	for index in 8:
		rect = rect.expand(camera.unproject_position(target.to_global(box.get_endpoint(index))))
	return rect


static func inside_slot(camera: Camera3D, target: Node3D, size: Vector3, point: Vector2) -> bool:
	return INTERACTION_AREA.has_point(point) and bounds(camera, target, size).grow(SNAP_PADDING).has_point(point)
