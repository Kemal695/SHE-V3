// =============================================================================
// SHE V3 — Typed models for the board's LAN (local-control) API
// =============================================================================
// MOB-15 (batch B): the wire shapes the ESP32 firmware serves over
// `/she/*` (firmware/v3/main/local_ctrl.c + local_ext.c):
//   GET /she/info     -> {node_id, sku, devices:[{name,type,channel,params:[…]}]}
//   GET /she/schedule -> {schedules:[{index,hour,minute,days_mask,relay,
//                                    action,one_shot}], count}
//   GET /she/scene    -> {scenes:[{index,name,actions:[{relay,on}]}], count}
//   GET /she/clock    -> {coarse, epoch, iso}
// All keys are exactly as the firmware emits them (short, snake_case-free).
// =============================================================================

/// One param of a board device: `{name, value}`.
class LocalParam {
  final String? name;

  /// The firmware's last value — bool, num or string depending on the param.
  final Object? value;

  const LocalParam({this.name, this.value});

  factory LocalParam.fromJson(Map<String, dynamic> json) => LocalParam(
        name: json['name']?.toString(),
        value: json['value'],
      );
}

/// One device as the board reports it (firmware `/she/info` device entry).
///
/// NOTE the board addresses a device by its FIRMWARE NAME ("Socket 5"), NOT by
/// any cloud id — that is the name [LocalControlService.sendCommand] needs.
class LocalBoardDevice {
  final String? name;
  final String? type;

  /// The relay CHANNEL index — what a local schedule addresses.
  final int? channel;

  final List<LocalParam> params;

  const LocalBoardDevice({
    this.name,
    this.type,
    this.channel,
    this.params = const [],
  });

  factory LocalBoardDevice.fromJson(Map<String, dynamic> json) =>
      LocalBoardDevice(
        name: json['name']?.toString(),
        type: json['type']?.toString(),
        channel: (json['channel'] as num?)?.toInt(),
        params: (json['params'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((p) => LocalParam.fromJson(p.cast<String, dynamic>()))
            .toList(),
      );

  /// The board-REPORTED Power, or null when the device has no bool Power param.
  bool? get powerValue {
    for (final p in params) {
      if (p.name == 'Power' && p.value is bool) return p.value as bool;
    }
    return null;
  }

  /// The first param with this name, or null.
  LocalParam? param(String name) {
    for (final p in params) {
      if (p.name == name) return p;
    }
    return null;
  }
}

/// The board's full `/she/info` payload.
class LocalBoardInfo {
  /// The board's self-reported node id ("SHE-R24-AABBCC") — how the cloud node
  /// and the board registry are matched.
  final String? nodeId;

  /// Board SKU ("SHE-R24"), best-effort.
  final String? sku;

  /// Every device the board knows about, in firmware order.
  final List<LocalBoardDevice> devices;

  const LocalBoardInfo({this.nodeId, this.sku, required this.devices});

  factory LocalBoardInfo.fromJson(Map<String, dynamic> json) => LocalBoardInfo(
        nodeId: json['node_id']?.toString(),
        sku: json['sku']?.toString(),
        devices: (json['devices'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((d) => LocalBoardDevice.fromJson(d.cast<String, dynamic>()))
            .toList(),
      );
}

/// One board-side schedule slot (`/she/schedule` entry).
class LocalSchedule {
  /// The slot index — what remove/delete addresses.
  final int index;

  final int hour;
  final int minute;

  /// bit0 = Sunday … bit6 = Saturday; 0x7F = daily; 0 = one-shot.
  final int daysMask;

  /// The relay CHANNEL index.
  final int relay;

  /// 1 = ON, 0 = OFF.
  final int action;

  /// 1 when days_mask marks this as a one-shot entry.
  final int oneShot;

  const LocalSchedule({
    required this.index,
    required this.hour,
    required this.minute,
    required this.daysMask,
    required this.relay,
    required this.action,
    this.oneShot = 0,
  });

  factory LocalSchedule.fromJson(Map<String, dynamic> json) => LocalSchedule(
        index: (json['index'] as num?)?.toInt() ?? 0,
        hour: (json['hour'] as num?)?.toInt() ?? 0,
        minute: (json['minute'] as num?)?.toInt() ?? 0,
        daysMask: (json['days_mask'] as num?)?.toInt() ?? 0x7F,
        relay: (json['relay'] as num?)?.toInt() ?? 0,
        action: (json['action'] as num?)?.toInt() ?? 0,
        oneShot: (json['one_shot'] as num?)?.toInt() ?? 0,
      );

  bool get on => action == 1;
}

/// One channel write inside a board-side scene (`{relay, on}`).
class LocalSceneAction {
  final int? relay;
  final bool? on;

  const LocalSceneAction({this.relay, this.on});

  factory LocalSceneAction.fromJson(Map<String, dynamic> json) =>
      LocalSceneAction(
        relay: (json['relay'] as num?)?.toInt(),
        on: json['on'] == true,
      );

  Map<String, dynamic> toJson() =>
      {'relay': relay, 'on': on ?? false};
}

/// One board-side scene slot (`/she/scene` entry).
class LocalScene {
  /// The slot index — what apply/remove addresses.
  final int index;

  final String? name;
  final List<LocalSceneAction> actions;

  const LocalScene({
    required this.index,
    this.name,
    required this.actions,
  });

  factory LocalScene.fromJson(Map<String, dynamic> json) => LocalScene(
        index: (json['index'] as num?)?.toInt() ?? 0,
        name: json['name']?.toString(),
        actions: (json['actions'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((a) => LocalSceneAction.fromJson(a.cast<String, dynamic>()))
            .toList(),
      );

  /// The wire shape this was decoded from — used to mirror the board's store to
  /// the cloud (local_store_sync PUTs this verbatim), so it must round-trip
  /// exactly what the firmware's `scene_to_json` emits.
  Map<String, dynamic> toJson() => {
        'index': index,
        'name': name,
        'actions': [for (final a in actions) a.toJson()],
      };
}

/// The board clock (`/she/clock`). `coarse == true` means the board lost power
/// and restored a stale time — schedules stay paused until SNTP.
class LocalClock {
  final bool coarse;
  final int? epoch;
  final String? iso;

  const LocalClock({required this.coarse, this.epoch, this.iso});

  factory LocalClock.fromJson(Map<String, dynamic> json) => LocalClock(
        coarse: json['coarse'] == true,
        epoch: (json['epoch'] as num?)?.toInt(),
        iso: json['iso']?.toString(),
      );
}
