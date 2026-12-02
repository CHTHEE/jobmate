import 'package:flutter/foundation.dart';

// A local invalidation only; authoritative unread values always come from RPCs.
final chatReadInvalidations = ValueNotifier<int>(0);
final _workforceReadInvalidations = ValueNotifier<int>(0);

ValueNotifier<int> chatReadInvalidationsFor({required bool workforce}) =>
    workforce ? _workforceReadInvalidations : chatReadInvalidations;
