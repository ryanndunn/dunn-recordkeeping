import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../models/saved_address.dart';
import '../../widgets/ledger_table.dart' show money;
import '../../widgets/payment_fields.dart' show amountText, parseAmount;

const _uuid = Uuid();

/// A session's extra expenses: things bought for it and billed with it.
/// Each can be changed (tap) or removed (asks first) while [enabled];
/// "Add an expense" adds one. Reports the whole new list.
class SessionExtrasList extends StatelessWidget {
  const SessionExtrasList({
    super.key,
    required this.extras,
    required this.onChanged,
    this.enabled = true,
  });

  final List<SessionExtra> extras;
  final ValueChanged<List<SessionExtra>> onChanged;

  /// False once the session is billed: shown, not changed.
  final bool enabled;

  Future<void> _edit(BuildContext context, SessionExtra x) async {
    final changed = await showExtraDialog(context, initial: x);
    if (changed == null) return;
    onChanged([
      for (final e in extras)
        if (e.id == x.id) changed else e,
    ]);
  }

  Future<void> _remove(BuildContext context, SessionExtra x) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove "${x.description}"?'),
        content: Text('${money(x.amount)} comes off the session\'s bill.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok == true) {
      onChanged([
        for (final e in extras)
          if (e.id != x.id) e,
      ]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final x in extras)
          ListTile(
            key: Key('extra:${x.id}'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: const Icon(Icons.shopping_bag_outlined),
            title: Text(x.description),
            onTap: enabled ? () => _edit(context, x) : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(money(x.amount), style: theme.textTheme.bodyLarge),
                if (enabled)
                  IconButton(
                    tooltip: 'Remove ${x.description}',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _remove(context, x),
                  ),
              ],
            ),
          ),
        if (enabled)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('addExtra'),
              onPressed: () async {
                final added = await showExtraDialog(context);
                if (added != null) onChanged([...extras, added]);
              },
              icon: const Icon(Icons.add),
              label: const Text('Add an expense'),
            ),
          )
        else if (extras.isEmpty)
          Text(
            'None',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}

/// Asks what was bought and what it cost ([initial] to change one).
/// Null if cancelled.
Future<SessionExtra?> showExtraDialog(
  BuildContext context, {
  SessionExtra? initial,
}) => showDialog<SessionExtra>(
  context: context,
  builder: (_) => _ExtraDialog(initial: initial),
);

class _ExtraDialog extends StatefulWidget {
  const _ExtraDialog({this.initial});

  final SessionExtra? initial;

  @override
  State<_ExtraDialog> createState() => _ExtraDialogState();
}

class _ExtraDialogState extends State<_ExtraDialog> {
  late final _what = TextEditingController(
    text: widget.initial?.description ?? '',
  );
  late final _amount = TextEditingController(
    text: amountText(widget.initial?.amount),
  );
  String? _error;

  @override
  void dispose() {
    _what.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _save() {
    final what = _what.text.trim();
    final amount = parseAmount(_amount.text);
    if (what.isEmpty) {
      setState(() => _error = 'Say what it was.');
      return;
    }
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter what it cost, like 24.99.');
      return;
    }
    Navigator.pop(
      context,
      SessionExtra(
        id: widget.initial?.id ?? _uuid.v4(),
        description: what,
        amount: amount,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.initial == null ? 'Add an expense' : 'Change expense'),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('extraWhat'),
            controller: _what,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'What was bought',
              hintText: 'e.g. Bins and labels',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('extraAmount'),
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,$]')),
            ],
            decoration: InputDecoration(
              labelText: 'Cost',
              prefixText: r'$ ',
              errorText: _error,
            ),
            onSubmitted: (_) => _save(),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _save,
        child: Text(widget.initial == null ? 'Add' : 'Save'),
      ),
    ],
  );
}
