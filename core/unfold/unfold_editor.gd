class_name UnfoldEditor
extends RefCounted
## 展開結果の手動編集（辺を切る / つなぐ）。結果は新しい UnfoldState として返す。


## {"state": UnfoldState or null, "error": String}
static func cut(state: UnfoldState, ei: int, settings: Unfolder.Settings = null) -> Dictionary:
	if state.is_cut(ei):
		return {"state": null, "error": "この辺はすでに切れています"}
	var cuts := state.edge_cut.duplicate()
	cuts[ei] = 1
	return {"state": Unfolder.build_from_cuts(state.mesh, cuts, settings), "error": ""}


static func join(state: UnfoldState, ei: int, settings: Unfolder.Settings = null) -> Dictionary:
	var mesh := state.mesh
	var e := mesh.edges[ei]
	if not state.is_cut(ei):
		return {"state": null, "error": "この辺はすでにつながっています"}
	if not e.is_manifold():
		return {"state": null, "error": "穴の縁や 3 面以上が集まる辺はつなげられません"}
	if not e.consistent:
		return {"state": null, "error": "両側の面の向きが揃っていないためつなげられません"}
	var ia := state.face_island[e.faces[0]]
	var ib := state.face_island[e.faces[1]]
	if ia < 0 or ib < 0:
		return {"state": null, "error": "展開されていない面の辺です"}
	if ia == ib:
		return {"state": null, "error": "同じパーツの中の辺はつなげられません（輪になって平らに広げられないため）"}
	var cuts := state.edge_cut.duplicate()
	cuts[ei] = 0
	var next := Unfolder.build_from_cuts(mesh, cuts, settings)
	var merged := next.island_of_face(e.faces[0])
	if Unfolder.island_overlaps(next, merged):
		return {"state": null, "error": "つなぐとパーツの中で面が重なるため、つなげません"}
	return {"state": next, "error": ""}


## 切る ⇔ つなぐ を切り替える
static func toggle(state: UnfoldState, ei: int, settings: Unfolder.Settings = null) -> Dictionary:
	return join(state, ei, settings) if state.is_cut(ei) else cut(state, ei, settings)
