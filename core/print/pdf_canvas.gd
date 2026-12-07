class_name PdfCanvas
extends PrintCanvas
## 最小限の PDF 1.4 出力。線・塗り・Helvetica の英数字のみ。
## 座標は mm のまま書き、ページ先頭で mm → pt の変換行列を掛ける。

const PT_PER_MM := 72.0 / 25.4

var _pages: Array[String] = []
var _sizes: Array[Vector2] = []
var _ops: PackedStringArray = PackedStringArray()


func begin_page(size_mm: Vector2) -> void:
	_ops = PackedStringArray()
	_sizes.append(size_mm)
	_ops.append("q %s 0 0 %s 0 0 cm 1 j" % [_n(PT_PER_MM), _n(PT_PER_MM)])


func end_page() -> void:
	_ops.append("Q")
	_pages.append("\n".join(_ops))


func stroke(pts: PackedVector2Array, closed: bool, color: Color, width: float, dash := PackedFloat32Array()) -> void:
	if pts.size() < 2:
		return
	var d := PackedStringArray()
	for v in dash:
		d.append(_n(v))
	var path := PackedStringArray()
	path.append("%s %s m" % [_n(pts[0].x), _n(pts[0].y)])
	for i in range(1, pts.size()):
		path.append("%s %s l" % [_n(pts[i].x), _n(pts[i].y)])
	_ops.append("%s %s %s RG %s w 0 J [%s] 0 d %s %s" % [
		_n(color.r), _n(color.g), _n(color.b), _n(width), " ".join(d), " ".join(path), "h S" if closed else "S"])


func fill(pts: PackedVector2Array, color: Color) -> void:
	if pts.size() < 3:
		return
	var path := PackedStringArray()
	path.append("%s %s m" % [_n(pts[0].x), _n(pts[0].y)])
	for i in range(1, pts.size()):
		path.append("%s %s l" % [_n(pts[i].x), _n(pts[i].y)])
	_ops.append("%s %s %s rg %s h f" % [_n(color.r), _n(color.g), _n(color.b), " ".join(path)])


func text(pos: Vector2, angle: float, size: float, t: String, color: Color) -> void:
	var c := cos(angle)
	var s := sin(angle)
	_ops.append("BT %s %s %s rg /F1 %s Tf %s %s %s %s %s %s Tm (%s) Tj ET" % [
		_n(color.r), _n(color.g), _n(color.b), _n(size), _n(c), _n(s), _n(-s), _n(c), _n(pos.x), _n(pos.y), escape(t)])


func page_count() -> int:
	return _pages.size()


## PDF 全体のバイト列
func to_bytes() -> PackedByteArray:
	var out := "%PDF-1.4\n"
	var offsets := PackedInt32Array()
	var objs: Array[String] = []
	var n := _pages.size()
	# 1: カタログ, 2: ページツリー, 3: フォント, 4.. : ページとその内容
	var kids := PackedStringArray()
	for i in n:
		kids.append("%d 0 R" % (4 + i * 2))
	objs.append("<< /Type /Catalog /Pages 2 0 R >>")
	objs.append("<< /Type /Pages /Kids [%s] /Count %d >>" % [" ".join(kids), n])
	objs.append("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>")
	for i in n:
		var sz := _sizes[i] * PT_PER_MM
		objs.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 %s %s] /Resources << /Font << /F1 3 0 R >> >> /Contents %d 0 R >>" % [
			_n(sz.x), _n(sz.y), 5 + i * 2])
		var content := _pages[i]
		objs.append("<< /Length %d >>\nstream\n%s\nendstream" % [content.length(), content])
	for i in objs.size():
		offsets.append(out.length())
		out += "%d 0 obj\n%s\nendobj\n" % [i + 1, objs[i]]
	var xref_pos := out.length()
	out += "xref\n0 %d\n0000000000 65535 f \n" % (objs.size() + 1)
	for off in offsets:
		out += "%010d 00000 n \n" % off
	out += "trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % [objs.size() + 1, xref_pos]
	return out.to_ascii_buffer()


func save(path: String) -> Error:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(to_bytes())
	f.close()
	return OK


## PDF 文字列のエスケープ。ASCII 以外は '?' に置き換える（標準フォントは日本語を持たない）。
static func escape(t: String) -> String:
	var out := ""
	for ch in t:
		var code := ch.unicode_at(0)
		if code < 32 or code > 126:
			out += "?"
		elif ch == "(" or ch == ")" or ch == "\\":
			out += "\\" + ch
		else:
			out += ch
	return out


static func _n(v: float) -> String:
	var s := "%.3f" % v
	if s.contains("."):
		s = s.rstrip("0").rstrip(".")
	return "0" if s == "-0" or s.is_empty() else s
