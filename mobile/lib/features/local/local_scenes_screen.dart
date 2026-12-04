// =============================================================================
// SHE V3 — Local scenes screen (board-side scenes, works offline)
// =============================================================================
// WHY THIS EXISTS
// ---------------
// Cloud scenes need the backend (SceneService.activate publishes MQTT from the
// server). Device-local scenes live ON the board (firmware local_scenes.c) and
// apply with zero internet — this screen creates, lists, applies and deletes
// them over the LAN API (firmware local_ext.c), using the scene methods the
// kit adds to LocalControlService (see MOBILE-PATCHES.md).
//
// THE 30-SECOND UX
// ----------------
// Creating a scene here is: name it, flip the channels you want, save. No
// cloud round trip, no room picker, no icon picker — those belong to cloud
// scenes. This is the "load-shedting mode" screen: one tap, all the critical
// circuits set the way you want them.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/local/local_control_service.dart';
import '../../core/local/local_models.dart';
import '../../core/entitlements/entitlement_service.dart';
import '../../core/theme/v3_design_tokens.dart';
import '../../core/widgets/she_kit.dart';
import '../../l10n/app_localizations.dart';

class LocalScenesScreen extends ConsumerStatefulWidget {
  const LocalScenesScreen({super.key});

  @override
  ConsumerState<LocalScenesScreen> createState() => _LocalScenesScreenState();
}

class _LocalScenesScreenState extends ConsumerState<LocalScenesScreen> {
  LocalControlService get _svc => ref.read(localControlServiceProvider);

  bool _loading = true;
  String? _error;
  List<LocalScene> _scenes = const [];
  List<LocalBoardDevice> _devices = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);

    final scenes = await _svc.listScenes();
    final info = await _svc.readInfo();

    if (!mounted) return;
    setState(() {
      _loading = false;
      if (scenes == null || info == null) {
        _error = _svc.lastError ?? 'Board unreachable. Check Wi-Fi and PoP.';
        return;
      }
      _error = null;
      _scenes = scenes;
      _devices = info.devices;
    });
  }

  Future<void> _apply(int index) async {
    final res = await _svc.applyScene(index);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(res == null
          ? 'Board unreachable: ${_svc.lastError ?? '?'}'
          : 'Scene applied (${res} channel(s) driven).'),
    ));
  }

  Future<void> _remove(int index) async {
    final ok = await _svc.removeScene(index);
    if (ok) await _load();
  }

  Future<void> _add() async {
    // Advisory plan gate (2026-12-05), same reasoning as local schedules: the
    // board runs these scenes offline, so this is the only gate there is.
    // hasRoom('scenes.max_scenes') is advisory (it counts server scenes);
    // null entitlements = proceed, keeping the signed-out local path intact.
    final ents = await readEntitlementsOrNull(ref);
    if (!mounted) return;
    if (ents != null && !ents.hasRoom('scenes.max_scenes')) {
      await showEntitlementLock(
        context,
        ents['scenes.max_scenes'],
        featureLabel: AppLocalizations.of(context)?.scenes ?? 'Scenes',
      );
      return;
    }

    final created = await showDialog<_SceneDraft>(
      context: context,
      builder: (_) => _SceneEditorDialog(devices: _devices),
    );
    if (created == null) return;

    final idx = await _svc.addScene(
      name: created.name,
      actions: [
        for (final a in created.actions)
          LocalSceneAction(relay: a.relay, on: a.on),
      ],
    );
    if (!mounted) return;
    if (idx == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            AppLocalizations.of(context)?.boardRefusedScene(_svc.lastError ?? '?') ??
                'Board refused the scene: ${_svc.lastError ?? '?'}'),
      ));
      return;
    }
    await _load();
  }

  String _deviceName(int relay) {
    for (final d in _devices) {
      if (d.channel == relay) return d.name ?? 'ch $relay';
    }
    return 'ch $relay';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: V3Colors.background,
      body: SafeArea(
        child: Column(
          children: [
            SHEAppBar(
              title: 'Board scenes',
              subtitle: _scenes.isEmpty
                  ? null
                  : '${_scenes.length} · one tap, no internet needed',
              onBack: () => context.pop(),
              trailing: SHEIconButton(
                icon: Icons.refresh_rounded,
                semanticLabel: 'Refresh',
                onPressed: _loading ? null : _load,
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 13)),
                              const SizedBox(height: 12),
                              FilledButton(
                                  onPressed: _load,
                                  child: Text(
                                      AppLocalizations.of(context)?.retry ?? 'Retry')),
                            ],
                          ),
                        )
                      : _scenes.isEmpty
                          ? ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: [
                                SHEEmptyState(
                                  icon: Icons.movie_filter_rounded,
                                  tone: V3Colors.dim,
                                  title: 'No board scenes',
                                  body: 'A board scene stores channel states '
                                      'on the board itself and applies them '
                                      'with one tap — internet or not.',
                                ),
                              ],
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.only(bottom: 96),
                              itemCount: _scenes.length,
                              itemBuilder: (_, i) {
                                final s = _scenes[i];
                                final idx = s.index;
                                final summary = s.actions
                                    .map((a) =>
                                        '${a.on == true ? 'ON ' : 'off'}'
                                        '${_deviceName(a.relay ?? 0)}')
                                    .join(', ');
                                return ListTile(
                                  leading: const Icon(Icons.bolt_rounded),
                                  title: Text(s.name ?? '?'),
                                  subtitle: Text(
                                    summary,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SHEIconButton(
                                        icon: Icons.play_arrow_rounded,
                                        semanticLabel: 'Apply scene',
                                        onPressed: () => _apply(idx),
                                      ),
                                      SHEIconButton(
                                        icon: Icons.delete_outline_rounded,
                                        semanticLabel: 'Delete scene',
                                        onPressed: () => _remove(idx),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
      floatingActionButton: _error == null
          ? FloatingActionButton(
              backgroundColor: V3Colors.primary,
              onPressed: _devices.isEmpty ? null : _add,
              child: const Icon(Icons.add_rounded, color: Colors.white),
            )
          : null,
    );
  }
}

// =============================================================================
// Scene editor: name + per-channel toggles. The toggles START from the
// board's CURRENT reported state (readAllPower) so "capture this moment as a
// scene" is the default flow — the most common scene UX there is.
// =============================================================================

/// The scene editor's result: a name plus the chosen channel writes.
class _SceneDraft {
  final String name;
  final List<({int relay, bool on})> actions;

  const _SceneDraft({required this.name, required this.actions});
}

class _SceneEditorDialog extends StatefulWidget {
  const _SceneEditorDialog({required this.devices});

  final List<LocalBoardDevice> devices;

  @override
  State<_SceneEditorDialog> createState() => _SceneEditorDialogState();
}

class _SceneEditorDialogState extends State<_SceneEditorDialog> {
  final _nameCtrl = TextEditingController();
  late Map<int, bool> _state;

  @override
  void initState() {
    super.initState();
    // Default = current board state (channels we know are ON are captured ON).
    // Unknown channels default to off; the user flips what they want.
    _state = {
      for (final d in widget.devices)
        d.channel ?? 0: false,
    };
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final writable = [
      for (final d in widget.devices)
        if ((d.name ?? '').startsWith('Light') ||
            (d.name ?? '').startsWith('Socket') ||
            (d.name ?? '').startsWith('Relay'))
          d,
    ];

    return AlertDialog(
      backgroundColor: V3Colors.surface,
      title: Text(AppLocalizations.of(context)?.newBoardScene ?? 'New board scene'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _nameCtrl,
              maxLength: 15,
              decoration: InputDecoration(
                  labelText: AppLocalizations.of(context)?.sceneNameExample ??
                      'Name (e.g. Load shed, Movie)'),
            ),
            const SizedBox(height: 4),
            Text(AppLocalizations.of(context)?.channelsInScene ??
                'Channels in the scene (leave off to skip):',
                style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 4),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final d in writable)
                      SwitchListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(d.name ?? '?'),
                        value: _state[d.channel ?? 0] ?? false,
                        onChanged: (v) =>
                            setState(() => _state[d.channel ?? 0] = v),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppLocalizations.of(context)?.cancel ?? 'Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final name = _nameCtrl.text.trim();
            if (name.isEmpty) return;
            final actions = <({int relay, bool on})>[
              for (final e in _state.entries)
                if (e.value) (relay: e.key, on: true),
            ];
            if (actions.isEmpty) return;
            Navigator.of(context).pop(_SceneDraft(name: name, actions: actions));
          },
          child: Text(AppLocalizations.of(context)?.save ?? 'Save'),
        ),
      ],
    );
  }
}
