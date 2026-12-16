// =============================================================================
// SHE V3 — Semantic intent resolver (cloud fallback)
// =============================================================================
// WHY THIS EXISTS
// ---------------
// The built-in grammar is fast, deterministic and works offline — but it only
// knows the phrasings someone wrote down. Customers say the same thing a
// hundred ways ("make it darker in here", "I'm cold", "bedroom please"), and
// every miss reads as "Robi doesn't understand me". This resolver asks the
// backend's assistant endpoint to turn such an utterance into the SAME
// structured intent the grammar produces, so everything downstream — safety
// policy, confirmation, executor, offline queue — is unchanged.
//
// It is a FALLBACK, not the primary path:
//   * called only when the grammar returns unknown or a low-confidence parse,
//     so ordinary commands stay local and instant;
//   * only for plans with `voice.advanced_interpretation` (the server enforces
//     it too);
//   * any failure (offline, no key, timeout, unusable reply) returns null and
//     the app answers with its own teaching fallback. Voice never dies because
//     a cloud credential is missing.
//
// The model can only answer with ids that are in the catalogue we send, and
// this file re-validates every id against that catalogue — it cannot invent a
// device, and no model-generated text ever reaches a device.
// =============================================================================

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/api_constants.dart';
import '../../../core/entitlements/entitlement_service.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/network/dio_client.dart';
import '../application/command_executor.dart' show VoiceContext;
import '../domain/command_nlu.dart';
import '../domain/voice_command.dart';

class SemanticIntentResolver {
  final Ref ref;
  SemanticIntentResolver(this.ref);

  /// Ask the assistant endpoint to interpret [transcript].
  ///
  /// Returns null whenever the answer cannot be used, for any reason — the
  /// caller then keeps the grammar's result and its own fallback message.
  Future<NluResult?> resolve({
    required String transcript,
    required List<String> hypotheses,
    required VoiceContext ctx,
    required String language,
    required bool amharic,
  }) async {
    final t = transcript.trim();
    if (t.length < 2) return null;

    // Client-side plan hint. If the entitlement list is not loaded we still
    // ask — the server is the gate and will answer 403 if the plan excludes it.
    final ents = ref.read(entitlementsProvider).valueOrNull;
    if (ents != null && !ents.allows('voice.advanced_interpretation')) {
      return null;
    }

    try {
      final dio = ref.read(dioProvider);
      final res = await dio.post(
        '${ApiConstants.apiPrefix}/assistant/interpret',
        data: {
          'transcript': t,
          'hypotheses': hypotheses,
          'language': language,
          'amharic': amharic,
          'answer_field': null,
          'candidates': const <String>[],
          'devices': [
            for (final d in ctx.devices)
              {'id': d.deviceId, 'label': d.label, 'name': d.deviceName},
          ],
          'groups': [
            for (final g in ctx.groups) {'id': g.id, 'name': g.name},
          ],
          'scenes': [
            for (final s in ctx.scenes) {'id': s.id, 'name': s.name},
          ],
          'automations': [
            for (final a in ctx.automations) {'id': a.id, 'name': a.name},
          ],
        },
        options: Options(sendTimeout: const Duration(seconds: 4), receiveTimeout: const Duration(seconds: 4)),
      );
      final data = res.data['data'];
      if (data is! Map) return null;
      final intent = semanticIntentFromJson(
        Map<String, dynamic>.from(data.cast<String, dynamic>()),
        ctx: ctx,
        transcript: t,
        language: language,
        amharic: amharic,
      );
      appLogger.d('semantic intent: ${intent?.action ?? 'none'} '
          '(rule fallback)');
      return intent;
    } catch (e) {
      // Expected offline / 503 / 403 — the grammar result stands.
      appLogger.d('semantic intent unavailable (${e.runtimeType})');
      return null;
    }
  }
}

/// Map the endpoint's JSON onto the app's own interpretation.
///
/// Pure, so it is unit-testable without Dio or a backend. Every id is resolved
/// against [ctx]; an id that is not in the catalogue is dropped, and a command
/// that ends up with no target at all returns null rather than guessing.
NluResult? semanticIntentFromJson(
  Map<String, dynamic> json, {
  required VoiceContext ctx,
  required String transcript,
  required String language,
  required bool amharic,
}) {
  final rawAction = (json['action'] ?? '').toString().toLowerCase();
  final action = switch (rawAction) {
    'turn_on' => VoiceAction.turnOn,
    'turn_off' => VoiceAction.turnOff,
    'turn_all_on' => VoiceAction.turnAllOn,
    'turn_all_off' => VoiceAction.turnAllOff,
    'turn_on_group' => VoiceAction.turnOnGroup,
    'turn_off_group' => VoiceAction.turnOffGroup,
    'activate_scene' => VoiceAction.activateScene,
    'run_automation' => VoiceAction.runAutomation,
    'enable_automation' => VoiceAction.enableAutomation,
    'disable_automation' => VoiceAction.disableAutomation,
    'query_state' => VoiceAction.queryState,
    'set_brightness' => VoiceAction.setBrightness,
    _ => VoiceAction.unknown,
  };
  if (action == VoiceAction.unknown) return null;

  final devices = <VoiceDevice>[];
  for (final id in (json['device_ids'] as List? ?? const [])) {
    for (final d in ctx.devices) {
      if (d.deviceId == id.toString()) {
        devices.add(d);
        break;
      }
    }
  }

  final groupRaw = (json['group'] ?? '').toString();
  final group = switch (groupRaw) {
    'lights' => 'lights',
    'sockets' => 'sockets',
    'all' => 'all',
    _ => null,
  };

  final groupId = (json['group_id'] ?? '').toString();
  VoiceGroup? deviceGroup;
  if (groupId.isNotEmpty) {
    for (final g in ctx.groups) {
      if (g.id == groupId) {
        deviceGroup = g;
        break;
      }
    }
  }

  final sceneIdRaw = (json['scene_id'] ?? '').toString();
  String? sceneId;
  if (sceneIdRaw.isNotEmpty) {
    for (final s in ctx.scenes) {
      if (s.id == sceneIdRaw) {
        sceneId = s.id;
        break;
      }
    }
  }

  final automationId = (json['automation_id'] ?? '').toString();
  VoiceAutomation? automation;
  if (automationId.isNotEmpty) {
    for (final a in ctx.automations) {
      if (a.id == automationId) {
        automation = a;
        break;
      }
    }
  }

  final levelRaw = json['level'];
  int? level;
  if (levelRaw is num && levelRaw >= 0 && levelRaw <= 100) {
    level = levelRaw.toInt();
  }

  // A target-specific action with no resolvable target must not fall through
  // to "all devices" — that would act on the whole home on a bad answer.
  final needsTarget = switch (action) {
    VoiceAction.turnOn ||
    VoiceAction.turnOff ||
    VoiceAction.turnOnGroup ||
    VoiceAction.turnOffGroup ||
    VoiceAction.activateScene ||
    VoiceAction.runAutomation ||
    VoiceAction.enableAutomation ||
    VoiceAction.disableAutomation ||
    VoiceAction.setBrightness =>
      true,
    _ => false,
  };
  if (needsTarget &&
      devices.isEmpty &&
      deviceGroup == null &&
      sceneId == null &&
      automation == null) {
    return null;
  }

  // The model's self-reported confidence is an input, not an authority: cap it
  // below the policy's auto-execute threshold? No — a confident, valid answer
  // should act. But never let it exceed 0.95, and never let it bypass the
  // policy: the policy still checks high-impact targets and confirmation.
  final rawConfidence = json['confidence'];
  var confidence = rawConfidence is num ? rawConfidence.toDouble() : 0.0;
  if (confidence.isNaN || confidence < 0) confidence = 0;
  if (confidence > 0.95) confidence = 0.95;

  return NluResult(
    transcript: transcript,
    normalized: transcript.toLowerCase(),
    language: language,
    action: action,
    devices: devices,
    group: group,
    sceneId: sceneId,
    deviceGroup: deviceGroup,
    automation: automation,
    level: level,
    confidence: confidence,
  );
}
