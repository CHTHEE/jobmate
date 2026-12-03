import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/loading_feedback.dart';

import 'work_attendance_location_service.dart';
import 'work_attendance_models.dart';

/// Returns the selected location only when the worker confirms attendance.
/// Returns null when the worker cancels.
class WorkAttendanceLocationDialog extends StatefulWidget {
  const WorkAttendanceLocationDialog({
    super.key,
    required this.jobTitle,
    this.workplace,
    required this.checkingIn,
    required this.canContinue,
    this.captureLocation,
  });

  final String jobTitle;
  final String? workplace;
  final bool checkingIn;
  final bool Function() canContinue;

  /// Optional override for tests; production uses the device GPS service.
  final Future<WorkAttendanceLocation> Function()? captureLocation;

  @override
  State<WorkAttendanceLocationDialog> createState() =>
      _WorkAttendanceLocationDialogState();
}

class _WorkAttendanceLocationDialogState
    extends State<WorkAttendanceLocationDialog> {
  final _locationService = WorkAttendanceLocationService();

  WorkAttendanceLocation? _location;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _capture();
  }

  Future<void> _capture() async {
    if (_loading || !widget.canContinue()) return;

    setState(() {
      _loading = true;
      _location = null;
    });

    final result =
        await (widget.captureLocation?.call() ?? _locationService.capture());

    if (!mounted) return;

    setState(() {
      _location = result;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final location = _location;
    final granted = location?.status == 'granted';
    final action = widget.checkingIn ? 'check-in' : 'check-out';

    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 460),
      icon: Icon(widget.checkingIn ? Icons.login : Icons.logout),
      title: Text('Confirm $action'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.jobTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (widget.workplace case final String workplace
                when workplace.isNotEmpty)
              Text(workplace),
            const SizedBox(height: 16),
            if (!widget.canContinue())
              const Text(
                'Your account changed. Close this dialog and reopen attendance.',
              )
            else if (_loading) ...[
              const LoadingStatus(label: 'Getting your location'),
              const SizedBox(height: 12),
              const Text(
                'Requesting your current device location. '
                'This may take up to 15 seconds.',
              ),
            ] else if (granted) ...[
              const Text(
                'Location captured successfully.',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Location details'),
                children: [
                  SelectableText(
                    'Latitude: ${location?.latitude}\n'
                    'Longitude: ${location?.longitude}',
                  ),
                ],
              ),
            ] else if (location != null) ...[
              Text(
                location.status == 'denied'
                    ? 'Location permission was denied.'
                    : 'Your device location is unavailable.',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              const Text(
                'You can retry GPS or continue without location. '
                'If you continue, the attendance record will show '
                'that GPS was not captured.',
              ),
            ],
            if (!_loading && widget.canContinue())
              TextButton(onPressed: _capture, child: const Text('Retry GPS')),
            const SizedBox(height: 16),
            const Text(
              'The server records the official attendance time '
              'and checks whether this action is allowed.',
            ),
          ],
        ),
      ),
      actions: [
        if (!widget.canContinue())
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          )
        else
          AttendanceDialogActions(
            onCancel: () => Navigator.pop(context),
            onConfirm: !_loading && location != null && widget.canContinue()
                ? () => Navigator.pop(context, location)
                : null,
            confirmLabel: granted || location == null
                ? 'Confirm $action'
                : 'Continue without GPS',
          ),
      ],
    );
  }
}

class AttendanceDialogActions extends StatelessWidget {
  const AttendanceDialogActions({
    super.key,
    required this.onCancel,
    required this.onConfirm,
    required this.confirmLabel,
  });

  final VoidCallback onCancel;
  final VoidCallback? onConfirm;
  final String confirmLabel;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: OutlinedButton(onPressed: onCancel, child: const Text('Cancel')),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: FilledButton(
          onPressed: onConfirm,
          child: Text(confirmLabel, textAlign: TextAlign.center),
        ),
      ),
    ],
  );
}
