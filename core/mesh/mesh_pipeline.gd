class_name MeshPipeline
extends RefCounted
## 読み込んだ生メッシュを、展開可能な状態に整える前処理。
## 頂点統合 → トポロジー構築 → 同一平面統合 → 未使用頂点の除去


class Settings:
	extends RefCounted
	## 頂点統合の許容誤差（バウンディングボックス対角線長に対する比）
	var weld_tolerance_ratio: float = 1e-5
	var merge_coplanar: bool = true
	## この角度以内なら同一平面とみなす（度）
	var coplanar_angle_deg: float = 1.0


static func process(raw: PCMesh, settings: Settings = null) -> PCMesh:
	if settings == null:
		settings = Settings.new()
	var diag := raw.get_aabb().size.length()
	var tolerance := maxf(diag * settings.weld_tolerance_ratio, 1e-9)

	var mesh := MeshWelder.weld(raw, tolerance)
	mesh.notes["source_vertices"] = raw.vertices.size()
	mesh.notes["source_faces"] = raw.faces.size()
	mesh.rebuild_topology()

	if settings.merge_coplanar:
		mesh = CoplanarMerger.merge(mesh, settings.coplanar_angle_deg)

	mesh.compact_vertices()
	mesh.rebuild_topology()
	return mesh
