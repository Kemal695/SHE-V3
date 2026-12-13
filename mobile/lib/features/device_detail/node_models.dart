// =============================================================================
// SHE V3 — Typed models for the Node domain (V3-API-SPECIFICATION §6)
// =============================================================================
// MOB-15 (batch B): hand-written fromJson factories for the wire shapes the
// NodeService decodes. The wire format is snake_case (NodeResponse /
// DeviceResponse / ParamResponse / GroupOut / TelemetryResponse on the
// backend); Dart fields are camelCase and the factories map between them.
//
// These are deliberately hand-written (no json_serializable/codegen) to match
// the rest of the codebase. Nullable fields are ones the API may omit.
// =============================================================================

// ─── GET /api/v3/homes → HomeResponse ───────────────────────────────────────

/// One home of the tenant.
class HomeSummary {
  /// The home's UUID. Read defensively as `id ?? home_id`: the key has appeared
  /// as both spellings across backends, and a hard read of the wrong one used
  /// to make every home look empty.
  final String? id;

  final String? name;
  final String? address;
  final double? latitude;
  final double? longitude;
  final String? ownerUserId;
  final String? createdAt;

  /// The CALLING user's role in this home — OWNER / ADMIN / MEMBER / GUEST.
  /// Null on an older backend that does not send `role`, or for a platform
  /// admin viewing a home they are not a member of. Never infer this from
  /// ownerUserId: that would silently mislabel an ADMIN as a plain MEMBER.
  final String? role;

  const HomeSummary({
    this.id,
    this.name,
    this.address,
    this.latitude,
    this.longitude,
    this.ownerUserId,
    this.createdAt,
    this.role,
  });

  factory HomeSummary.fromJson(Map<String, dynamic> json) => HomeSummary(
        id: (json['id'] ?? json['home_id'])?.toString(),
        name: json['name']?.toString(),
        address: json['address']?.toString(),
        latitude: (json['latitude'] as num?)?.toDouble(),
        longitude: (json['longitude'] as num?)?.toDouble(),
        ownerUserId: json['owner_user_id']?.toString(),
        createdAt: json['created_at']?.toString(),
        role: json['role']?.toString(),
      );
}

// ─── GET /homes/{homeId}/nodes + GET /nodes/{id} → NodeResponse ─────────────

/// A board (RainMaker node) as listed per home.
class NodeSummary {
  /// The node's cloud UUID (`nodes.id`) — what every app route addresses.
  final String? id;

  /// The human-facing node id ("SHE-R8-AABBCC").
  final String? nodeId;

  final String? macAddress;
  final String? normalizedMac;
  final String? sku;
  final String? name;
  final String? firmwareVersion;
  final String? hardwareRevision;
  final bool isOnline;
  final String? lastSeenAt;
  final String? provisionedAt;
  final String? homeId;
  final String? roomId;

  /// V53 — the controller's home is paused by quota conformance. Commands
  /// answer 403 RESOURCE_LOCKED, so the UI greys the board out.
  final bool isLocked;

  const NodeSummary({
    this.id,
    this.nodeId,
    this.macAddress,
    this.normalizedMac,
    this.sku,
    this.name,
    this.firmwareVersion,
    this.hardwareRevision,
    required this.isOnline,
    this.lastSeenAt,
    this.provisionedAt,
    this.homeId,
    this.roomId,
    this.isLocked = false,
  });

  factory NodeSummary.fromJson(Map<String, dynamic> json) => NodeSummary(
        id: json['id']?.toString(),
        nodeId: json['node_id']?.toString(),
        macAddress: json['mac_address']?.toString(),
        normalizedMac: json['normalized_mac']?.toString(),
        sku: json['sku']?.toString(),
        name: json['name']?.toString(),
        firmwareVersion: json['firmware_version']?.toString(),
        hardwareRevision: json['hardware_revision']?.toString(),
        isOnline: json['is_online'] == true,
        lastSeenAt: json['last_seen_at']?.toString(),
        provisionedAt: json['provisioned_at']?.toString(),
        homeId: json['home_id']?.toString(),
        roomId: json['room_id']?.toString(),
        isLocked: json['is_locked'] == true,
      );
}

// ─── GET /nodes/{id}/devices → DeviceResponse ───────────────────────────────

/// One device (relay channel / sensor) on a board.
class NodeDevice {
  /// The device's STABLE UUID (`node_devices.id`).
  final String? id;

  /// The firmware's stable ROLE name ("Light 1", "Socket 5") — how the board
  /// and local control address the channel. Immutable.
  final String? deviceName;

  /// Firmware type, e.g. `esp.device.switch`.
  final String? deviceType;

  /// The USER's rename. Null when the channel was never renamed — anything
  /// user-facing must fall back to [deviceName].
  final String? displayName;

  final int? channelIndex;

  /// Arbitrary firmware attributes — genuinely dynamic, kept as a raw map.
  final Map<String, dynamic>? attributes;

  /// True for internal firmware services (e.g. the OTA channel) that must not
  /// be rendered as user-facing devices.
  final bool isService;

  /// V53 — this device is paused by the quota sweep, either directly or
  /// because its home is paused. The row is shown greyed out and its toggle
  /// is disabled; the server would answer 403 RESOURCE_LOCKED anyway.
  final bool isLocked;

  /// The device's params. The list endpoint does NOT include them (the wire
  /// DeviceResponse has no params field), so this is empty unless a future
  /// payload carries them — readers already treat "no params" as "nothing to
  /// toggle".
  final List<NodeDeviceParam> params;

  const NodeDevice({
    this.id,
    this.deviceName,
    this.deviceType,
    this.displayName,
    this.channelIndex,
    this.attributes,
    required this.isService,
    this.isLocked = false,
    this.params = const [],
  });

  factory NodeDevice.fromJson(Map<String, dynamic> json) => NodeDevice(
        id: json['id']?.toString(),
        deviceName: json['device_name']?.toString(),
        deviceType: json['device_type']?.toString(),
        displayName: json['display_name']?.toString(),
        channelIndex: (json['channel_index'] as num?)?.toInt(),
        attributes: (json['attributes'] as Map?)
            ?.cast<String, dynamic>(),
        isService: json['is_service'] == true,
        isLocked: json['is_locked'] == true,
        params: (json['params'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((p) => NodeDeviceParam.fromJson(p.cast<String, dynamic>()))
            .toList(),
      );

  /// The wire shape this was decoded from — used to persist the offline device
  /// snapshot in exactly the format the server emits (see devices_screen's
  /// `_DeviceRow.raw`).
  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        if (deviceName != null) 'device_name': deviceName,
        if (deviceType != null) 'device_type': deviceType,
        if (displayName != null) 'display_name': displayName,
        if (channelIndex != null) 'channel_index': channelIndex,
        if (attributes != null) 'attributes': attributes,
        'is_service': isService,
        'is_locked': isLocked,
      };
}

// ─── GET /nodes/{id}/devices/{deviceId}/params → ParamResponse ──────────────

/// One parameter of a device, with its last known values.
class NodeDeviceParam {
  final String? id;

  /// "Power", "Brightness", "Temperature", …
  final String? paramName;

  /// Firmware param type (`esp.param.power`).
  final String? paramType;

  /// bool | int | float | string
  final String? dataType;

  /// toggle | slider | segmented | read_only
  final String? uiHint;

  /// ["read","write","persist"] — null-tolerant: an absent list means the
  /// firmware did not declare properties and the param is treated writable.
  final List<String>? properties;

  /// The last COMMANDED value — also written by our own commands, so it can
  /// claim "on" before the hardware confirmed anything.
  final Object? lastValue;

  /// V38 — the device-REPORTED value (source of truth, from the feedback
  /// circuit). Null when the device has not reported yet.
  final Object? reportedValue;

  final String? lastReportedAt;
  final double? minValue;
  final double? maxValue;

  const NodeDeviceParam({
    this.id,
    this.paramName,
    this.paramType,
    this.dataType,
    this.uiHint,
    this.properties,
    this.lastValue,
    this.reportedValue,
    this.lastReportedAt,
    this.minValue,
    this.maxValue,
  });

  factory NodeDeviceParam.fromJson(Map<String, dynamic> json) =>
      NodeDeviceParam(
        id: json['id']?.toString(),
        paramName: json['param_name']?.toString(),
        paramType: json['param_type']?.toString(),
        dataType: json['data_type']?.toString(),
        uiHint: json['ui_hint']?.toString(),
        properties: (json['properties'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList(),
        lastValue: json['last_value'],
        reportedValue: json['reported_value'],
        lastReportedAt: json['last_reported_at']?.toString(),
        minValue: (json['min_value'] as num?)?.toDouble(),
        maxValue: (json['max_value'] as num?)?.toDouble(),
      );

  /// Whether the firmware declared this param writable. An absent properties
  /// list means "no declaration" — treated as writable, exactly as before.
  bool get writable => properties?.contains('write') ?? true;
}

/// Param-list lookups shared by every switch that reads a device's Power.
extension NodeDeviceParamsX on List<NodeDeviceParam> {
  /// The first param with this name, or null when the device has none.
  NodeDeviceParam? firstByName(String name) {
    for (final p in this) {
      if (p.paramName == name) return p;
    }
    return null;
  }
}

// ─── GET /homes/{homeId}/device-groups → GroupOut ───────────────────────────

/// A user-defined device group.
class DeviceGroup {
  final String? id;
  final String? homeId;
  final String? name;

  /// Member device UUIDs. Read as `device_ids ?? deviceIds`: the backend used
  /// to serialise `deviceIds`, and the mismatch meant the app always saw an
  /// empty member list.
  final List<String> deviceIds;

  /// Bundled icon key for the card (migration V37), or an uploaded media path.
  final String? icon;

  /// Bundled hero photo key for the detail page.
  final String? image;
  final String? createdAt;

  const DeviceGroup({
    this.id,
    this.homeId,
    this.name,
    required this.deviceIds,
    this.icon,
    this.image,
    this.createdAt,
  });

  factory DeviceGroup.fromJson(Map<String, dynamic> json) => DeviceGroup(
        id: json['id']?.toString(),
        homeId: json['homeId']?.toString() ?? json['home_id']?.toString(),
        name: json['name']?.toString(),
        deviceIds: ((json['device_ids'] ?? json['deviceIds'])
                as List<dynamic>? ??
            const <dynamic>[])
            .map((e) => e.toString())
            .toList(),
        icon: json['icon']?.toString(),
        image: json['image']?.toString(),
        createdAt: json['createdAt']?.toString() ??
            json['created_at']?.toString(),
      );

  /// The wire shape this was decoded from — used to persist the offline group
  /// snapshot in the same format the server emits.
  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        if (homeId != null) 'homeId': homeId,
        if (name != null) 'name': name,
        'device_ids': deviceIds,
        if (icon != null) 'icon': icon,
        if (image != null) 'image': image,
        if (createdAt != null) 'createdAt': createdAt,
      };
}

// ─── POST /nodes/{id}/commands → CommandResponse ────────────────────────────

/// Result of an out-of-band command (`executeCommand` / `setGroup`).
class NodeCommandResult {
  final String? nodeId;
  final String? cmd;
  final bool accepted;
  final String? topic;

  /// `setGroup` outcome extras some server revisions attached — read
  /// defensively so a voice "all lights on" still reports a count when present.
  final int? applied;
  final int? count;

  const NodeCommandResult({
    this.nodeId,
    this.cmd,
    required this.accepted,
    this.topic,
    this.applied,
    this.count,
  });

  factory NodeCommandResult.fromJson(Map<String, dynamic> json) =>
      NodeCommandResult(
        nodeId: json['nodeId']?.toString() ?? json['node_id']?.toString(),
        cmd: json['cmd']?.toString(),
        accepted: json['accepted'] == true,
        topic: json['topic']?.toString(),
        applied: (json['applied'] as num?)?.toInt(),
        count: (json['count'] as num?)?.toInt(),
      );

  /// How many channels the board reports as driven (0 when it did not say).
  int get drivenCount => applied ?? count ?? 0;
}

// ─── POST /nodes/claim → ClaimResponse ──────────────────────────────────────

/// Result of a BLE-provisioning claim.
class ClaimResult {
  /// The claimed node's cloud UUID. The documented key is `node_db_id`, but the
  /// response has shipped other shapes — both spellings are kept so a rename
  /// never reads as "nothing to verify".
  final String? nodeDbId;

  final String? mqttBroker;

  /// The human-facing node id ("SHE-R8-AABBCC").
  final String? nodeId;

  const ClaimResult({this.nodeDbId, this.mqttBroker, this.nodeId});

  factory ClaimResult.fromJson(Map<String, dynamic> json) => ClaimResult(
        nodeDbId: (json['node_db_id'] ?? json['id'])?.toString(),
        mqttBroker: json['mqtt_broker']?.toString(),
        nodeId: json['node_id']?.toString(),
      );
}

// ─── GET /nodes/{id}/telemetry → TelemetryResponse ──────────────────────────

/// One sampled telemetry value.
class TelemetryPoint {
  final String? time;
  final String paramName;
  final Object? value;
  final String? unit;

  const TelemetryPoint({
    this.time,
    required this.paramName,
    this.value,
    this.unit,
  });

  factory TelemetryPoint.fromJson(Map<String, dynamic> json) => TelemetryPoint(
        time: json['time']?.toString(),
        paramName: json['param_name']?.toString() ?? '',
        value: json['value'],
        unit: json['unit']?.toString(),
      );
}

/// A telemetry time-series bucket.
class NodeTelemetry {
  final String? nodeId;
  final String? bucket;
  final List<TelemetryPoint> points;

  const NodeTelemetry({this.nodeId, this.bucket, required this.points});

  factory NodeTelemetry.fromJson(Map<String, dynamic> json) => NodeTelemetry(
        nodeId: json['nodeId']?.toString() ?? json['node_id']?.toString(),
        bucket: json['bucket']?.toString(),
        points: (json['points'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((p) => TelemetryPoint.fromJson(p.cast<String, dynamic>()))
            .toList(),
      );
}

// ─── GET /nodes/{id}/energy/daily → per-day rows ────────────────────────────

/// One day of energy history.
///
/// The endpoint has returned both `date`/`day` and `total_kwh`/`kwh` spellings
/// across revisions — both spellings are parsed and the [dayKey] / [kwhValue]
/// getters apply the same fallback chain the screens used to apply inline, so
/// nothing silently sums zeros.
class EnergyDailyPoint {
  final Object? date;
  final Object? day;
  final Object? totalKwh;
  final Object? kwh;
  final Object? energyKwh;
  final Object? energyWh;
  final Object? costEtb;

  const EnergyDailyPoint({
    this.date,
    this.day,
    this.totalKwh,
    this.kwh,
    this.energyKwh,
    this.energyWh,
    this.costEtb,
  });

  factory EnergyDailyPoint.fromJson(Map<String, dynamic> json) =>
      EnergyDailyPoint(
        date: json['date'],
        day: json['day'],
        totalKwh: json['total_kwh'],
        kwh: json['kwh'],
        energyKwh: json['energy_kwh'],
        energyWh: json['energy_wh'],
        costEtb: json['cost_etb'],
      );

  /// The day key ("YYYY-MM-DD…"), whichever spelling the server used.
  String? get dayKey => (date ?? day)?.toString();

  /// The day's kWh, whichever spelling the server used.
  Object? get kwhValue => totalKwh ?? kwh ?? energyKwh;
}

// ─── GET /nodes/{id}/energy → summary row ───────────────────────────────────

/// Energy + cost summary over a range.
///
/// The populated shape comes straight from the SQL row (snake_case aliases);
/// the empty-case shape the backend returns instead uses camelCase
/// (`energyWh`/`costEtb`/`avgPowerW`). Both spellings are parsed.
class NodeEnergySummary {
  final double? avgPowerW;
  final double? energyWhConsumed;
  final double? totalCostEtb;
  final double? avgVoltage;
  final double? avgCurrent;
  final double? avgPowerFactor;
  final double? avgFrequency;
  final int? sampleCount;
  final double? energyWh;
  final double? costEtb;

  const NodeEnergySummary({
    this.avgPowerW,
    this.energyWhConsumed,
    this.totalCostEtb,
    this.avgVoltage,
    this.avgCurrent,
    this.avgPowerFactor,
    this.avgFrequency,
    this.sampleCount,
    this.energyWh,
    this.costEtb,
  });

  factory NodeEnergySummary.fromJson(Map<String, dynamic> json) =>
      NodeEnergySummary(
        avgPowerW: ((json['avg_power_w'] ?? json['avgPowerW']) as num?)
            ?.toDouble(),
        energyWhConsumed: (json['energy_wh_consumed'] as num?)?.toDouble(),
        totalCostEtb: (json['total_cost_etb'] as num?)?.toDouble(),
        avgVoltage: (json['avg_voltage'] as num?)?.toDouble(),
        avgCurrent: (json['avg_current'] as num?)?.toDouble(),
        avgPowerFactor: (json['avg_pf'] as num?)?.toDouble(),
        avgFrequency: (json['avg_freq'] as num?)?.toDouble(),
        sampleCount: (json['sample_count'] as num?)?.toInt(),
        energyWh: (json['energyWh'] as num?)?.toDouble(),
        costEtb: (json['costEtb'] as num?)?.toDouble(),
      );
}
