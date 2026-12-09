class_name AssemblyPlanner
extends RefCounted
## 組み立て順の案内。部位ごとに、一番大きいパーツから始めて、
## すでに組んだパーツと「貼り合わせる辺の長さ」が一番長いパーツを次に貼る。
## 長く接するパーツから貼ると形が決まりやすく、最後に狭い所へ手を入れずに済むことが多い。


## 1 手順
class Step:
	extends RefCounted
	## pieces の番号
	var piece: int = -1
	## 部位
	var group: int = 0
	## 相手のパーツ番号 → 辺番号の配列（このパーツを、組んだ相手に貼る辺）
	var joins: Dictionary = {}
	## パーツ自身の辺どうしを貼る辺番号（筒を閉じるなど）
	var self_edges: PackedInt32Array = PackedInt32Array()
	## 部位の最初のパーツか
	var first: bool = false


## 全部位の手順を、部位の順に並べて返す
static func plan(pat: Pattern) -> Array[Step]:
	var mesh := pat.mesh
	# 面 → パーツ
	var face_piece := {}
	for pi in pat.pieces.size():
		for f in pat.pieces[pi].faces:
			face_piece[f] = pi
	# パーツ間の接合: links[a][b] = [辺番号...]、長さ
	var links := {}
	var link_len := {}
	var self_joins := {}
	for ei in pat.joint_owner:
		var e := mesh.edges[ei]
		if not face_piece.has(e.faces[0]) or not face_piece.has(e.faces[1]):
			continue
		var a: int = face_piece[e.faces[0]]
		var b: int = face_piece[e.faces[1]]
		var num: int = pat.edge_numbers.get(ei, 0)
		if a == b:
			if not self_joins.has(a):
				self_joins[a] = PackedInt32Array()
			self_joins[a].append(num)
			continue
		var length := mesh.edge_length(ei) * pat.scale
		for pair in [[a, b], [b, a]]:
			var key := Vector2i(pair[0], pair[1])
			if not links.has(key):
				links[key] = PackedInt32Array()
				link_len[key] = 0.0
			links[key].append(num)
			link_len[key] += length

	var steps: Array[Step] = []
	var groups := {}
	for pi in pat.pieces.size():
		var g := pat.pieces[pi].group
		if not groups.has(g):
			groups[g] = []
		groups[g].append(pi)
	var group_ids := groups.keys()
	group_ids.sort()
	for g in group_ids:
		var remaining: Array = groups[g].duplicate()
		var done := {}
		while not remaining.is_empty():
			# 次のパーツ: 組んだ物との接合が一番長いもの。なければ（最初・離れた塊）一番大きいもの
			var best := -1
			var best_len := -1.0
			for pi in remaining:
				var total := 0.0
				for d in done:
					total += link_len.get(Vector2i(pi, d), 0.0)
				var better := total > best_len + 1e-6
				if not better and absf(total - best_len) <= 1e-6 and best >= 0:
					better = pat.pieces[pi].area() > pat.pieces[best].area()
				if best < 0 or better:
					best = pi
					best_len = total
			var st := Step.new()
			st.piece = best
			st.group = g
			st.first = best_len <= 0.0
			for d in done:
				var key := Vector2i(best, d)
				if links.has(key):
					var nums: PackedInt32Array = links[key].duplicate()
					nums.sort()
					st.joins[d] = nums
			if self_joins.has(best):
				st.self_edges = self_joins[best].duplicate()
				st.self_edges.sort()
			steps.append(st)
			done[best] = true
			remaining.erase(best)
	return steps


## 印刷用の 1 行（ASCII）
static func step_text_ascii(pat: Pattern, index: int, st: Step) -> String:
	var name := pat.pieces[st.piece].name
	var parts := PackedStringArray()
	if st.self_edges.size() > 0:
		parts.append("close %s" % _nums(st.self_edges))
	for d in st.joins:
		parts.append("to %s: %s" % [pat.pieces[d].name, _nums(st.joins[d])])
	var t := "%d. %s" % [index + 1, name]
	if st.first and parts.is_empty():
		return t + "  (start)"
	if st.first:
		t += "  (start)"
	return t + "   " + "   ".join(parts)


## 画面用の 1 行
static func step_text(pat: Pattern, index: int, st: Step) -> String:
	var name := pat.pieces[st.piece].name
	var parts := PackedStringArray()
	if st.self_edges.size() > 0:
		parts.append("自分の辺 %s を閉じる" % _nums(st.self_edges))
	for d in st.joins:
		parts.append("%s に辺 %s を貼る" % [pat.pieces[d].name, _nums(st.joins[d])])
	var t := "%d. %s" % [index + 1, name]
	if st.first:
		t += "（土台）"
	if parts.is_empty():
		return t
	return t + ": " + "、".join(parts)


static func _nums(a: PackedInt32Array) -> String:
	var s := PackedStringArray()
	for n in a:
		s.append(str(n))
	return ", ".join(s)
