class_name OwnerCheckpointFixture
extends RefCounted

static var _codec: OwnerCheckpointCodec


static func codec() -> OwnerCheckpointCodec:
	if not _codec:
		_codec = LegacyCheckpointRecords.for_profile(LegacyActorInput.layout())
	return _codec
