extends SceneTree
func _initialize() -> void:
	print("CLASS_VOCABULARY ", JSON.stringify(ClassDB.get_class_list()))
	print("TEXTEDIT_PROPERTIES ", JSON.stringify(ClassDB.class_get_property_list("TextEdit")))
	quit()
