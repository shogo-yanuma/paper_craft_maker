class_name CoplanarMerger
extends RefCounted
## 隣接する同一平面の面を 1 枚の多角形にまとめる。
## 段ボールでは不要な折り線が致命的なので、展開前に必ず通す。


## src は rebuild_topology() 済みであること。戻り値はトポロジー未構築。
static func merge(src: PCMesh, max_angle_deg: float) -> PCMesh:
	var thr := deg_to_rad(max_angle_deg)
	var dst := PCMesh.new()
	dst.vertices = src.vertices.duplicate()
	dst.notes = src.notes.duplicate()
	dst.groups = src.groups.duplicate()

	var visited := PackedByteArray()
	visited.resize(src.faces.size())
	visited.fill(0)
	var merged_groups := 0
	var failed_groups := 0

	for seed in src.faces.size():
		if visited[seed]:
			continue
		visited[seed] = 1
		var seed_n := src.faces[seed].normal
		var group := PackedInt32Array([seed])
		if seed_n != Vector3.ZERO:
			var queue := PackedInt32Array([seed])
			var head := 0
			while head < queue.size():
				var f := queue[head]
				head += 1
				for ei in src.face_edges[f]:
					var e := src.edges[ei]
					if not e.is_manifold() or not e.consistent:
						continue
					var other := e.other_face(f)
					if other < 0 or visited[other]:
						continue
					var on := src.faces[other].normal
					if src.faces[other].group != src.faces[seed].group:
						continue
					if on == Vector3.ZERO or on.angle_to(seed_n) > thr:
						continue
					visited[other] = 1
					group.append(other)
					queue.append(other)

		if group.size() == 1:
			_copy_face(src, dst, seed)
		elif _emit_merged(src, dst, group):
			merged_groups += 1
		else:
			failed_groups += 1
			for f in group:
				_copy_face(src, dst, f)

	dst.notes["coplanar_angle_deg"] = max_angle_deg
	dst.notes["merged_groups"] = merged_groups
	dst.notes["merge_failed_groups"] = failed_groups
	return dst


static func _copy_face(src: PCMesh, dst: PCMesh, fi: int) -> void:
	var f := src.faces[fi]
	dst.add_face(f.verts.duplicate(), f.uvs.duplicate(), f.source_faces.duplicate(), f.group)


## グループの外周を 1 本のループとして取り出して面を追加する。穴や分岐があれば false。
static func _emit_merged(src: PCMesh, dst: PCMesh, group: PackedInt32Array) -> bool:
	var in_group := {}
	for f in group:
		in_group[f] = true

	var next := {}       # 始点頂点 → 終点頂点
	var uv_at := {}      # 始点頂点 → UV
	var has_uv := true
	var boundary_count := 0
	var sources := PackedInt32Array()

	for f in group:
		var face := src.faces[f]
		sources.append_array(face.source_faces)
		has_uv = has_uv and face.has_uvs()
		var n := face.verts.size()
		for i in n:
			var e := src.edges[src.face_edges[f][i]]
			if e.is_manifold() and e.consistent and in_group.has(e.other_face(f)):
				continue
			var a := face.verts[i]
			if next.has(a):
				return false  # 頂点で接するだけの分岐（非単純）
			next[a] = face.verts[(i + 1) % n]
			if face.has_uvs():
				uv_at[a] = face.uvs[i]
			boundary_count += 1

	if boundary_count < 3:
		return false

	var start: int = next.keys()[0]
	var loop := PackedInt32Array()
	var cur := start
	while true:
		loop.append(cur)
		cur = next[cur]
		if cur == start or loop.size() > boundary_count:
			break
	if loop.size() != boundary_count:
		return false  # 穴あき、または複数ループ

	var pts := PackedVector3Array()
	for v in loop:
		pts.append(src.vertices[v])
	var normal := PolygonUtil.newell_normal(pts).normalized()
	if PolygonUtil.triangulate(pts, normal).is_empty():
		return false  # 自己交差など

	var uvs := PackedVector2Array()
	if has_uv:
		for v in loop:
			uvs.append(uv_at[v])
	dst.add_face(loop, uvs, sources, src.faces[group[0]].group)
	return true
