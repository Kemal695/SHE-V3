// =============================================================================
// SHE V3 — Node service (Riverpod provider)
// =============================================================================
// V3-API-SPECIFICATION §6. The typed models for the decoded payloads live in
// node_models.dart (MOB-15 batch B).
// =============================================================================

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/api_constants.dart';
import '../../core/network/dio_client.dart';
import 'node_models.dart';

final nodeServiceProvider = Provider<NodeService>((ref) => NodeService(ref));

class NodeService {
  final Ref ref;
  NodeService(this.ref);

  Dio get _dio => ref.read(dioProvider);

  Future<List<HomeSummary>> listHomes() async {
    final response = await _dio.get('/api/v3/homes');
    return [
      for (final h in (response.data['data'] as List<dynamic>? ?? const []))
        if (h is Map) HomeSummary.fromJson(h.cast<String, dynamic>()),
    ];
  }

  /// PATCH /homes/{id} — currently only used to store the home's coordinates,
  /// which the foreground geofence measures distance against (V43).
  Future<void> updateHomeLocation(
    String homeId, {
    required double latitude,
    required double longitude,
  }) async {
    await _dio.patch(
      '/api/v3/homes/$homeId',
      data: {'latitude': latitude, 'longitude': longitude},
    );
  }

  Future<List<NodeSummary>> listNodesByHome(String homeId) async {
    final response = await _dio.get(ApiConstants.homeNodes(homeId));
    return [
      for (final n in (response.data['data'] as List<dynamic>? ?? const []))
        if (n is Map) NodeSummary.fromJson(n.cast<String, dynamic>()),
    ];
  }

  Future<NodeSummary> getNode(String nodeId) async {
    final response = await _dio.get(ApiConstants.node(nodeId));
    return NodeSummary.fromJson(
        (response.data['data'] as Map).cast<String, dynamic>());
  }

  Future<List<NodeDevice>> listDevices(String nodeId) async {
    final response = await _dio.get(ApiConstants.nodeDevices(nodeId));
    return [
      for (final d in (response.data['data'] as List<dynamic>? ?? const []))
        if (d is Map) NodeDevice.fromJson(d.cast<String, dynamic>()),
    ];
  }

  Future<List<NodeDeviceParam>> listParams(String nodeId, String deviceId) async {
    final response = await _dio.get(ApiConstants.nodeParams(nodeId, deviceId));
    return [
      for (final p in (response.data['data'] as List<dynamic>? ?? const []))
        if (p is Map) NodeDeviceParam.fromJson(p.cast<String, dynamic>()),
    ];
  }

  /// V3-API-SPECIFICATION §6 — write parameter command.
  /// Canonical body is FLAT: {"Power": true} or {"Brightness": 75}
  /// (the backend also still tolerates the legacy {"params": {...}} wrapper).
  ///
  /// [params] stays a raw map on purpose: it is the request body itself and the
  /// param set is genuinely open-ended. The response envelope is not read by
  /// any caller, so nothing is returned.
  Future<void> writeParams(
      String nodeId, String deviceId, Map<String, dynamic> params) async {
    await _dio.put(
      ApiConstants.nodeParams(nodeId, deviceId),
      data: params,
    );
  }

  /// ISO-8601 timestamp in UTC, safe to send as a backend `from`/`to` query param.
  ///
  /// `DateTime.toIso8601String()` omits the offset for a *local* DateTime, so the wire value
  /// looked like `2026-09-14T14:18:16.183777` with no zone. The backend binds these as `Instant`,
  /// which requires one, and rejected them with
  /// `DateTimeParseException: ... could not be parsed at index 26` — an unhandled 500 that left
  /// the Energy screen blank. Converting to UTC makes Dart append the `Z` designator.
  String _isoUtc(DateTime dt) => dt.toUtc().toIso8601String();

  Future<NodeTelemetry> getTelemetry(
      String nodeId, {DateTime? from, DateTime? to, String? param}) async {
    final queryParams = <String, dynamic>{
      'from': _isoUtc(from ?? DateTime.now().subtract(const Duration(days: 1))),
      'to': _isoUtc(to ?? DateTime.now()),
      'bucket': '5m',
    };
    if (param != null) queryParams['param'] = param;
    final response = await _dio.get(
      ApiConstants.nodeTelemetry(nodeId),
      queryParameters: queryParams,
    );
    return NodeTelemetry.fromJson(
        (response.data['data'] as Map).cast<String, dynamic>());
  }

  Future<List<EnergyDailyPoint>> getEnergyDaily(String nodeId,
      {int days = 7}) async {
    final response = await _dio.get(
      '${ApiConstants.nodeEnergy(nodeId)}/daily',
      queryParameters: {'days': days},
    );
    return [
      for (final r in (response.data['data'] as List<dynamic>? ?? const []))
        if (r is Map) EnergyDailyPoint.fromJson(r.cast<String, dynamic>()),
    ];
  }

  Future<NodeEnergySummary> getEnergy(
      String nodeId, {DateTime? from, DateTime? to}) async {
    final response = await _dio.get(ApiConstants.nodeEnergy(nodeId), queryParameters: {
      'from': _isoUtc(from ?? DateTime.now().subtract(const Duration(days: 1))),
      'to': _isoUtc(to ?? DateTime.now()),
    });
    return NodeEnergySummary.fromJson(
        (response.data['data'] as Map).cast<String, dynamic>());
  }

  /// POST /api/v3/nodes/{id}/commands — out-of-band system command
  /// (V3-MQTT-STANDARDS §3.2). Fire-and-forget: a 200 means "queued", not "done".
  Future<void> executeCommand(
    String nodeId,
    String cmd, {
    String? reason,
  }) async {
    await _dio.post(
      ApiConstants.nodeCommands(nodeId),
      data: {
        'cmd': cmd,
        if (reason != null) 'reason': reason,
      },
    );
  }

  /// Drive a master/group intent (ADR-015) — "lights" | "sockets" | "all".
  ///
  /// Deliberately not a loop of per-channel [writeParams] calls. On the 24-relay
  /// board the lights are channels 0-7 and 16-23 with the sockets in between, so
  /// "all lights off" sent as "every channel off" would also kill the sockets;
  /// the device applies the group mask atomically instead.
  Future<NodeCommandResult> setGroup(
    String nodeId,
    String group,
    bool on, {
    String? reason,
  }) async {
    final response = await _dio.post(
      ApiConstants.nodeCommands(nodeId),
      data: {
        'cmd': 'group_set',
        'group': group,
        'on': on,
        if (reason != null) 'reason': reason,
      },
    );
    return NodeCommandResult.fromJson(
        (response.data['data'] as Map).cast<String, dynamic>());
  }

  // ─── Device rename + custom device groups (migration V36) ─────────────────

  /// PATCH /api/v3/nodes/{nodeId}/devices/{deviceId} — set display_name.
  /// Passing null/empty clears the custom name (the UI falls back to device_name).
  Future<void> renameDevice(
      String nodeId, String deviceId, String? displayName) async {
    await _dio.patch(
      ApiConstants.nodeDevice(nodeId, deviceId),
      data: {'display_name': displayName},
    );
  }

  /// GET /api/v3/homes/{homeId}/device-groups
  Future<List<DeviceGroup>> listDeviceGroups(String homeId) async {
    final response = await _dio.get(ApiConstants.homeDeviceGroups(homeId));
    return [
      for (final g in (response.data['data'] as List<dynamic>? ?? const []))
        if (g is Map) DeviceGroup.fromJson(g.cast<String, dynamic>()),
    ];
  }

  /// POST /api/v3/homes/{homeId}/device-groups — {name, device_ids[], icon?, image?}
  ///
  /// `icon` / `image` are short asset keys (migration V37): the icon names a
  /// bundled glyph for the card, the image names a bundled photo for the detail
  /// hero. Both are optional — omitting them leaves the group to derive an icon
  /// from its members and show no hero photo.
  Future<void> createDeviceGroup(
    String homeId,
    String name,
    List<String> deviceIds, {
    String? icon,
    String? image,
  }) async {
    await _dio.post(
      ApiConstants.homeDeviceGroups(homeId),
      data: {
        'name': name,
        'device_ids': deviceIds,
        if (icon != null) 'icon': icon,
        if (image != null) 'image': image,
      },
    );
  }

  /// PATCH /api/v3/device-groups/{id} — {name?, device_ids?, icon?, image?}
  ///
  /// Only the keys you pass are sent, and the backend only overwrites what it
  /// receives — so a rename alone leaves a previously chosen icon/image intact.
  Future<void> updateDeviceGroup(
    String groupId,
    String? name,
    List<String>? deviceIds, {
    String? icon,
    String? image,
  }) async {
    await _dio.patch(
      ApiConstants.deviceGroup(groupId),
      data: {
        if (name != null) 'name': name,
        if (deviceIds != null) 'device_ids': deviceIds,
        if (icon != null) 'icon': icon,
        if (image != null) 'image': image,
      },
    );
  }

  /// DELETE /api/v3/device-groups/{id}
  Future<void> deleteDeviceGroup(String groupId) async {
    await _dio.delete(ApiConstants.deviceGroup(groupId));
  }

  /// POST /api/v3/device-groups/{id}/set — {on}
  Future<void> setDeviceGroup(String groupId, bool on) async {
    await _dio.post(
      ApiConstants.deviceGroupSet(groupId),
      data: {'on': on},
    );
  }

  /// POST /api/v3/auth/claim-token — 10-min TTL claim JWT (P1-3).
  Future<String> claimToken() async {
    final response = await _dio.post('/api/v3/auth/claim-token');
    return response.data['data']['claim_token'] as String;
  }

  /// POST /api/v3/nodes/claim — [config] stays a raw map because it is the
  /// node self-description the firmware dictates (genuinely dynamic).
  Future<ClaimResult> claim({
    required String mac,
    required String claimToken,
    required String sku,
    String? homeId,
    Map<String, dynamic>? config,
  }) async {
    final response = await _dio.post(ApiConstants.nodeClaim, data: {
      'mac': mac,
      'claim_token': claimToken,
      'sku': sku,
      'home_id': homeId,
      'config': config ?? {},
    });
    return ClaimResult.fromJson(
        (response.data['data'] as Map).cast<String, dynamic>());
  }
}
