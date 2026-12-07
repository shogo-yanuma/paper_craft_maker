extends TestCase


func test_quad_faces_are_preserved() -> void:
	var m := load_sample("house.obj")
	assert_eq(m.vertices.size(), 10)
	assert_eq(m.faces.size(), 7)
	assert_eq(m.faces[3].verts.size(), 5, "gable wall is a pentagon")


func test_index_formats_and_negative_indices() -> void:
	var text := """
v 0 0 0
v 1 0 0
v 1 1 0
v 0 1 0
vt 0 0
vt 1 0
vt 1 1
vt 0 1
vn 0 0 1
f 1/1/1 2/2/1 3/3/1
f -4//1 -2//1 -1//1
f 1/1 3/3 4/4
"""
	var m := ObjImporter.parse(text)
	assert_not_null(m, ObjImporter.last_error)
	if m == null:
		return
	assert_eq(m.faces.size(), 3)
	assert_eq(m.faces[1].verts, PackedInt32Array([0, 2, 3]))
	assert_true(m.faces[0].has_uvs())
	assert_false(m.faces[1].has_uvs())
	assert_eq(m.faces[2].uvs[2], Vector2(0, 1))


func test_out_of_range_index_is_error() -> void:
	var m := ObjImporter.parse("v 0 0 0\nv 1 0 0\nv 1 1 0\nf 1 2 5\n")
	assert_true(m == null)
	assert_true(ObjImporter.last_error.contains("範囲外"))


func test_no_faces_is_error() -> void:
	assert_true(ObjImporter.parse("v 0 0 0\n") == null)
