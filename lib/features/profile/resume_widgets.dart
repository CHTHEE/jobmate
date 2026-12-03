import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/design_primitives.dart';
import '../applications/resume_pdf_opener.dart';
import 'resume_repository.dart';

const resumeRequirements = 'PDF only · Maximum 5 MB';

class ResumeDocumentIcon extends StatelessWidget {
  const ResumeDocumentIcon({super.key, this.upload = false});

  final bool upload;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.all(9),
        child: Icon(
          upload ? Icons.upload_file_outlined : Icons.picture_as_pdf_outlined,
          color: colors.onPrimaryContainer,
        ),
      ),
    );
  }
}

class ResumeDocumentCard extends StatelessWidget {
  ResumeDocumentCard({
    super.key,
    required ResumeFile file,
    required this.actions,
    this.uploadDateLabel,
    this.attachment,
  }) : name = file.name,
       size = file.size,
       uploadedAt = file.uploadedAt,
       status = null;

  const ResumeDocumentCard.selected({
    super.key,
    required this.name,
    required this.size,
    required this.status,
    required this.actions,
  }) : uploadedAt = null,
       uploadDateLabel = null,
       attachment = null;

  final String name;
  final int size;
  final DateTime? uploadedAt;
  final String? status;
  final List<Widget> actions;
  final String? uploadDateLabel;
  final Widget? attachment;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = uploadedAt;
    final metadata = [
      if (size > 0)
        if (size < 1024)
          '$size B'
        else
          '${(size / 1024).toStringAsFixed(1)} KiB',
      if (date != null)
        'Uploaded ${uploadDateLabel ?? MaterialLocalizations.of(context).formatMediumDate(date.toLocal())}',
    ];
    return WorkspaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const ResumeDocumentIcon(),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: theme.textTheme.titleSmall),
                    if (status != null || metadata.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          if (status case final label?)
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                label,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                            ),
                          for (final item in metadata)
                            Text(item, style: theme.textTheme.bodySmall),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (status != null) ...[
            const SizedBox(height: 10),
            const Text(
              'Saving updates My Resume and selects this PDF for the application.',
            ),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
          ],
          if (attachment case final controls?) ...[
            const Divider(height: 24),
            controls,
          ],
        ],
      ),
    );
  }
}

class ViewPersonalResumeButton extends StatefulWidget {
  const ViewPersonalResumeButton({
    super.key,
    required this.file,
    required this.gateway,
    required this.checkSession,
    this.enabled = true,
    this.openUrl,
    this.showIcon = false,
  });

  final ResumeFile file;
  final ResumeGateway gateway;
  final VoidCallback checkSession;
  final bool enabled;
  final Future<bool> Function(Uri)? openUrl;
  final bool showIcon;

  @override
  State<ViewPersonalResumeButton> createState() =>
      _ViewPersonalResumeButtonState();
}

class _ViewPersonalResumeButtonState extends State<ViewPersonalResumeButton> {
  final _opener = createResumePdfOpener();
  ResumePdfWindow? _window;
  (Uri, DateTime)? _retryLink;
  bool _busy = false;
  String? _error;

  Future<void> _view() async {
    if (_busy || !widget.enabled) return;
    final opener = widget.openUrl ?? _opener.open;
    final retry = _retryLink;
    final requested = DateTime.now();
    final useRetry = retry != null && requested.isBefore(retry.$2);
    setState(() {
      _busy = true;
      _error = null;
      _retryLink = null;
    });
    try {
      widget.checkSession();
      if (_opener.isWeb && widget.openUrl == null && !useRetry) {
        _window = _opener.reserve();
      }
      final url = useRetry
          ? retry.$1
          : await widget.gateway.documentUrl(widget.file);
      if (!mounted) return;
      widget.checkSession();
      final opened = _opener.isWeb && widget.openUrl == null && !useRetry
          ? _window?.navigate(url) ?? false
          : await opener(url);
      if (!mounted) return;
      widget.checkSession();
      if (opened) {
        _window = null;
      } else {
        if (_opener.isWeb) {
          _retryLink = (
            url,
            useRetry ? retry.$2 : requested.add(const Duration(seconds: 45)),
          );
        }
        _error = _opener.isWeb
            ? 'Allow PDF windows in your browser and try View PDF again.'
            : 'Unable to open the PDF. Please retry.';
      }
    } catch (_) {
      _error = 'Unable to open the PDF. Please retry.';
    } finally {
      _window?.close();
      _window = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _window?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.enabled && !_busy ? _view : null;
    final label = ActionButtonLabel(label: 'View PDF', loading: _busy);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showIcon)
          OutlinedButton.icon(
            onPressed: action,
            icon: const Icon(Icons.picture_as_pdf_outlined),
            label: label,
          )
        else
          OutlinedButton(onPressed: action, child: label),
        if (_error case final error?)
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }
}
