@tool
class_name ModuleSettings
extends Resource
## Extend with exported scalar properties. The manifest classifies every property.


func required_modules(_settings: Dictionary) -> PackedStringArray:
	return PackedStringArray()


## Optional domain constraint on a declared, type-checked scalar.
func setting_error(_key: String, _value: Variant) -> String:
	return ""
