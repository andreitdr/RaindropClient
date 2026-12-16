import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/widgets/adaptive.dart';
import '../controllers/own_username.dart';
import '../models/username.dart';

/// Asks for a new username on [serverId] and claims it.
///
/// Like the channel name dialog it stays open while the request is in flight
/// and when the server refuses the name, showing why under the field.
Future<void> showUsernameDialog(BuildContext context, String serverId) =>
    showDialog<void>(
      context: context,
      builder: (_) => UsernameDialog(serverId: serverId),
    );

class UsernameDialog extends ConsumerStatefulWidget {
  const UsernameDialog({super.key, required this.serverId});

  final String serverId;

  @override
  ConsumerState<UsernameDialog> createState() => _UsernameDialogState();
}

class _UsernameDialogState extends ConsumerState<UsernameDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _controller = TextEditingController(
    text: ref.read(ownUsernameProvider(widget.serverId)),
  );
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Other capitals are a change: the server takes them without asking
  /// whether the name is free.
  bool get _changed =>
      _controller.text.trim() != ref.read(ownUsernameProvider(widget.serverId));

  Future<void> _submit() async {
    if (_submitting || !_changed) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref
          .read(ownUsernameProvider(widget.serverId).notifier)
          .change(_controller.text.trim());
      if (mounted) Navigator.pop(context);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Renamed from another device meanwhile: what counts as a change moves.
    ref.watch(ownUsernameProvider(widget.serverId));
    return AlertDialog(
      title: const Text('Change username'),
      content: SizedBox(
        width: 360,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _controller,
                autofocus: true,
                autocorrect: false,
                enabled: !_submitting,
                maxLength: kUsernameMaxLength,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Username',
                  helperText: 'Letters, digits and _ . - only',
                  errorMaxLines: 3,
                  counterText: '',
                ),
                autovalidateMode: AutovalidateMode.onUserInteraction,
                validator: validateUsername,
                onChanged: (_) => setState(() => _error = null),
                onFieldSubmitted: (_) => _submit(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ],
              const SizedBox(height: 12),
              Text(
                'Only on this server. Your old name becomes free for someone '
                'else to take.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submitting || !_changed ? null : _submit,
          child: _submitting
              ? const AdaptiveActivityIndicator(size: 18)
              : const Text('Save'),
        ),
      ],
    );
  }
}

/// The person's username on [serverId], opening [showUsernameDialog]. Draws
/// nothing when not signed in there.
class UsernameTile extends ConsumerWidget {
  const UsernameTile({super.key, required this.serverId, this.contentPadding});

  final String serverId;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final username = ref.watch(ownUsernameProvider(serverId));
    if (username == null) return const SizedBox.shrink();
    return ListTile(
      contentPadding: contentPadding,
      leading: const Icon(Icons.alternate_email),
      title: const Text('Username'),
      subtitle: Text(username),
      trailing: const Icon(Icons.edit_outlined, size: 18),
      onTap: () => showUsernameDialog(context, serverId),
    );
  }
}
