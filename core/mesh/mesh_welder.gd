class_name MeshWelder
extends RefCounted
## 近接頂点の統合と、退化面・重複面の除去。


## tolerance 以内の頂点を 1 つにまとめた新しいメッシュを返す（トポロジーは未構築）。
static func weld(src: PCMesh, tolerance: float) -> PCMesh:
	var dst := PCMesh.new()
	var cell := maxf(tolerance, 1e-12)
	var grid := {}
	var remap := PackedInt32Array()
	remap.resize(src.vertices.size())

	for i in src.vertices.size():
		var p := src.vertices[i]
		var c := Vector3i(floori(p.x / cell), floori(p.y / cell), floori(p.z / cell))
		var found := -1
		for dx in range(-1, 2):
			for dy in range(-1, 2):
				for dz in range(-1, 2):
					var bucket: PackedInt32Array = grid.get(c + Vector3i(dx, dy, dz), PackedInt32Array())
					for j in bucket:
						if dst.vertices[j].distance_to(p) <= tolerance:
							found = j
							break
					if found >= 0:
						break
				if found >= 0:
					break
			if found >= 0:
				break
		if found < 0:
			found = dst.add_vertex(p)
			var list: PackedInt32Array = grid.get(c, PackedInt32Array())
			list.append(found)
			grid[c] = list
		remap[i] = found

	var seen := {}
	var removed_degenerate := 0
	var removed_duplicate := 0
	var min_area := maxf(tolerance * tolerance * 0.01, 1e-14)

	for fi in src.faces.size():
		var f := src.faces[fi]
		var has_uv := f.has_uvs()
		var verts := PackedInt32Array()
		var uvs := PackedVector2Array()
		for i in f.verts.size():
			var v := remap[f.verts[i]]
			if not verts.is_empty() and verts[verts.size() - 1] == v:
				continue
			verts.append(v)
			if has_uv:
				uvs.append(f.uvs[i])
		# 先頭と末尾の重複
		while verts.size() > 1 and verts[0] == verts[verts.size() - 1]:
			verts.remove_at(verts.size() - 1)
			if has_uv:
				uvs.remove_at(uvs.size() - 1)
		if verts.size() < 3:
			removed_degenerate += 1
			continue
		var pts := PackedVector3Array()
		for v in verts:
			pts.append(dst.vertices[v])
		if PolygonUtil.newell_normal(pts).length() * 0.5 < min_area:
			removed_degenerate += 1
			continue
		var sorted := verts.duplicate()
		sorted.sort()
		var key := str(sorted)
		if seen.has(key):
			removed_duplicate += 1
			continue
		seen[key] = true
		var source := f.source_faces if not f.source_faces.is_empty() else PackedInt32Array([fi])
		dst.add_face(verts, uvs, source)

	dst.notes = src.notes.duplicate()
	dst.notes["weld_tolerance"] = tolerance
	dst.notes["welded_vertices"] = src.vertices.size() - dst.vertices.size()
	dst.notes["removed_degenerate_faces"] = removed_degenerate
	dst.notes["removed_duplicate_faces"] = removed_duplicate
	return dst
