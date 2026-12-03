@tool
class_name ProfileFormat
extends RefCounted

const SEGMENT := "[a-z][a-z0-9]*(?:_[a-z0-9]+)*"
const NUMBER := "(?:0|[1-9][0-9]*)"
const PRE_ID := "(?:" + NUMBER + "|[0-9A-Za-z-]*[A-Za-z-][0-9A-Za-z-]*)"
const SEMVER := (
	"("
	+ NUMBER
	+ ")\\.("
	+ NUMBER
	+ ")\\.("
	+ NUMBER
	+ ")"
	+ "(?:-("
	+ PRE_ID
	+ "(?:\\."
	+ PRE_ID
	+ ")*))?(?:\\+[0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*)?"
)


static func matches(value: String, pattern: String) -> bool:
	return RegEx.create_from_string("\\A(?:" + pattern + ")\\z").search(value) != null


static func key(value: String) -> bool:
	return matches(value, SEGMENT)


static func module_id(value: String) -> bool:
	return matches(value, SEGMENT + "\\." + SEGMENT)


static func contract(value: String) -> bool:
	return matches(value, SEGMENT + "(?:\\." + SEGMENT + "){2}")


static func action_id(value: String) -> bool:
	return key(value) and value.contains("_") and not value.begins_with("ui_")


static func path(value: String) -> bool:
	if value.begins_with("uid://"):
		return ResourceUID.text_to_id(value) != ResourceUID.INVALID_ID
	return value.begins_with("res://") and value.length() > 6 and value == value.simplify_path()


static func semver(value: String) -> bool:
	return matches(value, SEMVER)


static func _parts(version: String) -> PackedStringArray:
	return RegEx.create_from_string("\\A" + SEMVER + "\\z").search(version).strings


static func _number_order(left: String, right: String) -> int:
	if left.length() != right.length():
		return signi(left.length() - right.length())
	return signi(left.casecmp_to(right))


static func _pre_order(left: String, right: String) -> int:
	if left.is_empty() or right.is_empty():
		return int(left.is_empty()) - int(right.is_empty())
	var a := left.split(".")
	var b := right.split(".")
	for index in mini(a.size(), b.size()):
		if a[index] == b[index]:
			continue
		var numeric_a := matches(a[index], "[0-9]+")
		var numeric_b := matches(b[index], "[0-9]+")
		if numeric_a and numeric_b:
			return _number_order(a[index], b[index])
		if numeric_a != numeric_b:
			return -1 if numeric_a else 1
		return signi(a[index].casecmp_to(b[index]))
	return signi(a.size() - b.size())


static func _accepts(version: String, token: String) -> bool:
	var operator := "="
	for prefix: String in [">=", "<=", ">", "<", "=", "^", "~"]:
		if token.begins_with(prefix):
			operator = prefix
			token = token.substr(prefix.length())
			break
	if not semver(token):
		return false
	var a := _parts(version)
	var b := _parts(token)
	var comparison := 0
	for index in range(1, 4):
		comparison = _number_order(a[index], b[index])
		if comparison != 0:
			break
	if comparison == 0:
		comparison = _pre_order(a[4], b[4])
	match operator:
		">":
			return comparison > 0
		"<":
			return comparison < 0
		">=":
			return comparison >= 0
		"<=":
			return comparison <= 0
		"~":
			return comparison >= 0 and a[1] == b[1] and a[2] == b[2]
		"^":
			for index in range(1, 4):
				if a[index] != b[index]:
					return false
				if b[index] != "0":
					break
			return comparison >= 0
	return comparison == 0


static func valid_constraint(constraint: String) -> bool:
	if constraint == "*":
		return true
	var tokens := constraint.split(" ", false)
	for token in tokens:
		if not matches(token, "(?:>=|<=|>|<|=|\\^|~)?" + SEMVER):
			return false
	return not tokens.is_empty()


static func accepts(version: String, constraint: String) -> bool:
	if not semver(version) or not valid_constraint(constraint):
		return false
	if constraint != "*":
		for token in constraint.split(" ", false):
			if not _accepts(version, token):
				return false
	return true


static func scalar(value: Variant) -> bool:
	return (
		typeof(value) in [TYPE_BOOL, TYPE_INT, TYPE_STRING] or (value is float and is_finite(value))
	)


static func sorted_keys(values: Dictionary) -> Array:
	var keys := values.keys()
	keys.sort()
	return keys
