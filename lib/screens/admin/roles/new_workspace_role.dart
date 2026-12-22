import 'package:flutter/material.dart';

import '../../../models/admin_records.dart';
import '../../../providers/api_provider.dart';
import '../../../core/roles/mobile_access.dart';

class NewWorkspaceRole extends StatefulWidget {
  final RecordMap source;
  const NewWorkspaceRole(this.source, {super.key});
  @override
  State<NewWorkspaceRole> createState() => _NewRoleState();
}

class _NewRoleState extends State<NewWorkspaceRole> {
  final name = TextEditingController();
  final description = TextEditingController();
  late final available = roleTemplate(widget.source);
  late final selected = {
    for (final m in available.entries)
      m.key: {for (final a in m.value.keys) a: false},
  };
  bool busy = false;
  String? error;
  @override
  void dispose() {
    name.dispose();
    description.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (busy) return;
    final p = ApiProviderScope.read(context);
    final role = name.text.trim();
    final grants = [
      for (final m in selected.entries)
        for (final a in m.value.entries)
          if (a.value) '${m.key} · ${a.key}',
    ];
    if (role.isEmpty || grants.isEmpty) {
      setState(() {
        error = 'Enter a role name and select access.';
      });
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Create $role?'),
          scrollable: true,
          content: Text('Own records only\n\n${grants.join('\n')}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Create role'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      if (!verifiedOwner(p.authMe)) throw StateError('Session changed');
      await p.service.createWorkspaceRole({
        'name': role,
        'workspace': widget.source['workspace'],
        'description': description.text.trim(),
        'data_scope': 'own',
        'permissions': selected,
      });
      p.resetRoleCatalog();
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted)
        setState(() {
          error = 'Could not confirm creation. Refresh the role list before retrying.';
        });
    } finally {
      if (mounted)
        setState(() {
          busy = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('New staff role')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Workspace · ${widget.source["workspace"]}'),
          const Text(
            'Own records only. Select a subset of the template permissions. No staff will be assigned.',
          ),
          TextField(
            controller: name,
            enabled: !busy,
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'Role name'),
          ),
          TextField(
            controller: description,
            enabled: !busy,
            maxLength: 300,
            decoration: const InputDecoration(labelText: 'Description'),
          ),
          for (final m in available.entries)
            if (m.value.containsValue(true))
              ExpansionTile(
                title: Text(labelFor(m.key)),
                children: [
                  for (final a in m.value.entries)
                    if (a.value)
                      CheckboxListTile(
                        title: Text(labelFor(a.key)),
                        value: selected[m.key]![a.key],
                        onChanged: busy
                            ? null
                            : (v) => setState(() {
                                final flags = selected[m.key]!;
                                flags[a.key] = v == true;
                                if (a.key == 'view' && v != true)
                                  flags.updateAll((_, _) => false);
                                if (v == true && m.value['view'] == true)
                                  flags['view'] = true;
                              }),
                      ),
                ],
              ),
          if (error != null) Text(error!),
          FilledButton(
            onPressed: busy ? null : save,
            child: const Text('Review permissions'),
          ),
        ],
      ),
    ),
  );
}
