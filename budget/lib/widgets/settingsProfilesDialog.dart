import 'package:budget/struct/settingsProfiles.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:flutter/material.dart';

Future<void> showSettingsProfilesDialog(BuildContext context) async {
  await showDialog(
    context: context,
    builder: (dialogCtx) => const _SettingsProfilesDialog(),
  );
}

class _SettingsProfilesDialog extends StatefulWidget {
  const _SettingsProfilesDialog();

  @override
  State<_SettingsProfilesDialog> createState() =>
      _SettingsProfilesDialogState();
}

class _SettingsProfilesDialogState extends State<_SettingsProfilesDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  SettingsProfileScope _selectedScope = SettingsProfileScope.global;
  List<RemoteSettingsProfile> _profiles = [];
  bool _loading = true;
  bool _busy = false;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    _loadProfiles();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadProfiles() async {
    setState(() {
      _loading = true;
      _errorMsg = null;
    });
    try {
      final List<RemoteSettingsProfile> items =
          await listRemoteSettingsProfiles();
      if (!mounted) return;
      setState(() {
        _profiles = items;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _saveProfile() async {
    final String name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() {
        _errorMsg = 'Enter a profile name (e.g. Global, Desktop, Mobile).';
      });
      return;
    }
    setState(() {
      _busy = true;
      _errorMsg = null;
    });
    try {
      await saveRemoteSettingsProfile(name: name, scope: _selectedScope);
      _nameCtrl.clear();
      await _loadProfiles();
      if (!mounted) return;
      setState(() {
        _busy = false;
      });
      openSnackbar(SnackbarMessage(
        title: "Saved settings profile '$name'",
        icon: Icons.cloud_upload_rounded,
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMsg = e.toString();
      });
    }
  }

  Future<void> _applyProfile(RemoteSettingsProfile profile) async {
    setState(() {
      _busy = true;
      _errorMsg = null;
    });
    try {
      final int count = await applyRemoteSettingsProfile(profile);
      if (!mounted) return;
      setState(() {
        _busy = false;
      });
      openSnackbar(SnackbarMessage(
        title: "Loaded '${profile.name}' ($count settings)",
        icon: Icons.check_circle_rounded,
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMsg = e.toString();
      });
    }
  }

  Future<void> _deleteProfile(RemoteSettingsProfile profile) async {
    setState(() {
      _busy = true;
      _errorMsg = null;
    });
    try {
      await deleteRemoteSettingsProfile(profile.fileName);
      await _loadProfiles();
      if (!mounted) return;
      setState(() {
        _busy = false;
      });
      openSnackbar(SnackbarMessage(
        title: "Deleted '${profile.name}'",
        icon: Icons.delete_rounded,
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMsg = e.toString();
      });
    }
  }

  String _formatDate(DateTime dt) {
    final DateTime local = dt.toLocal();
    final String y = local.year.toString();
    final String m = local.month.toString().padLeft(2, '0');
    final String d = local.day.toString().padLeft(2, '0');
    final String hh = local.hour.toString().padLeft(2, '0');
    final String mm = local.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Settings Profiles'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Save named configuration profiles to your sync server (sync credentials are never included) and load them on any device.',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 14),
              const Text(
                'Save Current Settings',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _nameCtrl,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Profile name',
                  hintText: 'e.g. Global, Desktop, Mobile',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<SettingsProfileScope>(
                value: _selectedScope,
                decoration: const InputDecoration(
                  labelText: 'Scope',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: SettingsProfileScope.values
                    .map(
                      (scope) => DropdownMenuItem(
                        value: scope,
                        child: Text(scope.label),
                      ),
                    )
                    .toList(),
                onChanged: _busy
                    ? null
                    : (val) {
                        if (val != null) {
                          setState(() {
                            _selectedScope = val;
                          });
                        }
                      },
              ),
              const SizedBox(height: 6),
              Text(
                _selectedScope.description,
                style: TextStyle(
                  fontSize: 11.5,
                  color: Theme.of(context).textTheme.bodySmall?.color,
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: ElevatedButton.icon(
                  onPressed: _busy ? null : _saveProfile,
                  icon: const Icon(Icons.cloud_upload_rounded, size: 18),
                  label: const Text('Save Profile'),
                ),
              ),
              const Divider(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Saved Profiles',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    onPressed: _busy || _loading ? null : _loadProfiles,
                  ),
                ],
              ),
              if (_errorMsg != null) ...[
                const SizedBox(height: 4),
                Text(
                  _errorMsg!,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_profiles.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'No profiles saved on the server yet.',
                    style: TextStyle(fontSize: 12.5),
                  ),
                )
              else
                ..._profiles.map(
                  (profile) => Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Theme.of(context).dividerColor,
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                profile.name,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${profile.scope.label} · ${_formatDate(profile.updatedAt)}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.color,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed:
                              _busy ? null : () => _applyProfile(profile),
                          child: const Text('Load'),
                        ),
                        IconButton(
                          tooltip: 'Delete',
                          icon: const Icon(Icons.delete_outline_rounded,
                              size: 18),
                          onPressed:
                              _busy ? null : () => _deleteProfile(profile),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
