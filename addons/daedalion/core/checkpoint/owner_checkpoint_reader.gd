class_name OwnerCheckpointReader
extends RefCounted

var codec: OwnerCheckpointCodec
var _stream := StreamPeerBuffer.new()


func _init(bound_codec: OwnerCheckpointCodec) -> void:
	codec = bound_codec


func read(data: PackedByteArray) -> OwnerCheckpointSnapshot:
	return codec.read_stream(data, _stream)
