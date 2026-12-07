class_name SvgCanvas
extends PrintCanvas
## SVG 出力（1 ページ分）。単位 mm。レーザーカッター用の色分けは M7 で整える。

var _size := Vector2.ZERO
var _body: PackedStringArray = PackedStringArray()


func begin_page(size_mm: Vector2) -> void:
	_size = size_mm
	_body = PackedStringArray()


func stroke(pts: PackedVector2Array, closed: bool, color: Color, width: float, dash := PackedFloat32Array()) -> void:
	if pts.size() < 2:
		return
	var attrs := 'fill="none" stroke="#%s" stroke-width="%s"' % [color.to_html(false), _n(width)]
	if not dash.is_empty():
		var d := PackedStringArray()
		for v in dash:
			d.append(_n(v))
		attrs += ' stroke-dasharray="%s"' % ",".join(d)
	_body.append('<%s points="%s" %s/>' % ["polygon" if closed else "polyline", _points(pts), attrs])


func fill(pts: PackedVector2Array, color: Color) -> void:
	if pts.size() >= 3:
		_body.append('<polygon points="%s" fill="#%s" stroke="none"/>' % [_points(pts), color.to_html(false)])


func text(pos: Vector2, angle: float, size: float, t: String, color: Color) -> void:
	var p := _v(pos)
	_body.append('<text transform="translate(%s %s) rotate(%s)" font-family="Helvetica, Arial, sans-serif" font-size="%s" fill="#%s">%s</text>' % [
		_n(p.x), _n(p.y), _n(-rad_to_deg(angle)), _n(size), color.to_html(false), t.xml_escape()])


func to_string_svg() -> String:
	return '<?xml version="1.0" encoding="UTF-8"?>\n<svg xmlns="http://www.w3.org/2000/svg" width="%smm" height="%smm" viewBox="0 0 %s %s">\n%s\n</svg>\n' % [
		_n(_size.x), _n(_size.y), _n(_size.x), _n(_size.y), "\n".join(_body)]


func save(path: String) -> Error:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(to_string_svg())
	f.close()
	return OK


## SVG は y 下向き
func _v(p: Vector2) -> Vector2:
	return Vector2(p.x, _size.y - p.y)


func _points(pts: PackedVector2Array) -> String:
	var parts := PackedStringArray()
	for p in pts:
		var q := _v(p)
		parts.append("%s,%s" % [_n(q.x), _n(q.y)])
	return " ".join(parts)


static func _n(v: float) -> String:
	return PdfCanvas._n(v)
