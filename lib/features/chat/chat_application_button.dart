import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../shared/navigation/app_routes.dart';
import 'chat_dependencies.dart';
import 'chat_repository.dart';

/// Lazy creation only on a deliberate participant action.
class ChatApplicationButton extends StatefulWidget {
  const ChatApplicationButton({
    super.key,
    required this.applicationId,
    this.employer = false,
    this.enabled = true,
    this.filled = false,
    this.fullWidth = false,
    this.compact = false,
    this.icon = Icons.chat_bubble_outline,
    this.createRepository,
    this.navigate,
  });
  final String applicationId;
  final bool employer, enabled;
  final bool filled, fullWidth;
  final bool compact;
  final IconData icon;
  final ChatRepository Function()? createRepository;

  /// Allows a modal host to dismiss its overlay before opening the same route.
  final Future<void> Function(String path)? navigate;
  @override
  State<ChatApplicationButton> createState() => _ChatApplicationButtonState();
}

class _ChatApplicationButtonState extends State<ChatApplicationButton> {
  bool _busy = false;
  String? _error;
  Future<void> _open() async {
    if (_busy || !widget.enabled) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final application = widget.applicationId;
    ChatRepository? repo;
    try {
      repo = (widget.createRepository ?? authenticatedChatRepository)();
      final actor = repo.source.userId;
      final id = await repo.getOrCreate(application);
      if (!mounted || widget.applicationId != application) return;
      if (repo.source.userId != actor) throw const ChatSessionChanged();
      final root = widget.employer
          ? AppRoutes.employerMessages
          : AppRoutes.messages;
      if (widget.navigate case final navigate?) {
        await navigate('$root/$id');
      } else {
        await context.push<void>('$root/$id');
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = chatError(error);
        });
      }
    } finally {
      repo?.dispose();
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final onPressed = widget.enabled && !_busy ? _open : null;
    final icon = Icon(widget.icon);
    final description = widget.employer
        ? 'Message Applicant'
        : 'Message Employer';
    final text = Text(
      _busy
          ? 'Opening conversation…'
          : widget.compact
          ? 'Message'
          : description,
      semanticsLabel: widget.compact && !_busy ? description : null,
      textAlign: TextAlign.center,
    );
    final label = widget.compact && !_busy
        ? Tooltip(message: description, excludeFromSemantics: true, child: text)
        : text;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: widget.fullWidth
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.start,
      children: [
        widget.filled
            ? FilledButton.icon(onPressed: onPressed, icon: icon, label: label)
            : OutlinedButton.icon(
                onPressed: onPressed,
                icon: icon,
                label: label,
              ),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }
}
