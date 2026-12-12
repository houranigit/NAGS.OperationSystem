import 'package:flutter/foundation.dart';

import 'operations_api.dart';
import 'signalr_channel.dart';

typedef CatalogChannelState = SignalRChannelState;

/// The retained server hub sends invalidation hints for permission-checked reads.
class CatalogChannel extends SignalRChannel {
  CatalogChannel(this.api, {required this.onChange, required this.onConnect})
    : super(
        connect: api.connectCatalogHub,
        isActive: () => api.isActive,
        target: 'change',
        onInvocation: (argument) {
          if (argument case {'table': final String table}) {
            onChange(table);
            return true;
          }
          return false;
        },
        onConnect: onConnect,
      );

  final OperationsApi api;
  final ValueChanged<String> onChange;
  final VoidCallback onConnect;
}
