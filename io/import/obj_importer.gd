class_name ObjImporter
extends RefCounted
## Wavefront OBJ の読み込み。多角形面はそのまま保持する。
## 対応: v, vt, f（v / v/vt / v//vn / v/vt/vn、負のインデックス）。その他の行は無視。

static var last_error: String = ""


static func load_file(path: String) -> PCMesh:
	last_error = ""
	if not FileAccess.file_exists(path):
		last_error = "ファイルが見つかりません: %s" % path
		return null
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		last_error = "ファイルを読み込めないか、空です: %s" % path
		return null
	var mesh := parse(text)
	if mesh != null:
		mesh.notes["source_path"] = path
	return mesh


static func parse(text: String) -> PCMesh:
	last_error = ""
	var mesh := PCMesh.new()
	var texcoords := PackedVector2Array()
	var line_no := 0

	for raw_line in text.split("\n"):
		line_no += 1
		var line := raw_line.replace("\t", " ").strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		var parts := line.split(" ", false)
		match parts[0]:
			"v":
				if parts.size() < 4:
					last_error = "%d 行目: 頂点の座標が足りません" % line_no
					return null
				mesh.add_vertex(Vector3(parts[1].to_float(), parts[2].to_float(), parts[3].to_float()))
			"vt":
				if parts.size() < 2:
					last_error = "%d 行目: UV の座標が足りません" % line_no
					return null
				var tv := parts[2].to_float() if parts.size() > 2 else 0.0
				texcoords.append(Vector2(parts[1].to_float(), tv))
			"f":
				var verts := PackedInt32Array()
				var uvs := PackedVector2Array()
				var has_uv := true
				for k in range(1, parts.size()):
					var refs := parts[k].split("/")
					var vi := _resolve(refs[0].to_int(), mesh.vertices.size())
					if vi < 0:
						last_error = "%d 行目: 頂点インデックスが範囲外です (%s)" % [line_no, refs[0]]
						return null
					verts.append(vi)
					if refs.size() > 1 and not refs[1].is_empty():
						var ti := _resolve(refs[1].to_int(), texcoords.size())
						if ti < 0:
							last_error = "%d 行目: UV インデックスが範囲外です (%s)" % [line_no, refs[1]]
							return null
						uvs.append(texcoords[ti])
					else:
						has_uv = false
				if verts.size() < 3:
					continue
				var source := PackedInt32Array([mesh.faces.size()])
				mesh.add_face(verts, uvs if has_uv else PackedVector2Array(), source)
			_:
				pass  # o, g, s, usemtl, mtllib, vn などは無視

	if mesh.faces.is_empty():
		last_error = "面が 1 つもありません"
		return null
	return mesh


## OBJ の 1 始まり / 負のインデックスを 0 始まりに変換する。範囲外なら -1。
static func _resolve(idx: int, count: int) -> int:
	var r := idx - 1 if idx > 0 else count + idx
	return r if r >= 0 and r < count else -1
