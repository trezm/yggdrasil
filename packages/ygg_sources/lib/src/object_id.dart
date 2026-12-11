/// Validation of git object ids that come from outside the process.
library;

final _objectId = RegExp(r'^(?:[0-9a-f]{40}|[0-9a-f]{64})$');

/// Whether [value] is a full, lower-case hexadecimal SHA-1 (40 characters)
/// or SHA-256 (64 characters) object id. Such a value can never be mistaken
/// for a command-line option or a revision expression.
bool isObjectId(String value) => _objectId.hasMatch(value);
