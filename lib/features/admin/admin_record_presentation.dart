import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/navigation/app_routes.dart';

class AdminCompanyLink extends StatelessWidget {
  const AdminCompanyLink({
    super.key,
    required this.companyId,
    this.enabled = true,
  });

  final Object? companyId;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final id = companyId;
    final router = GoRouter.maybeOf(context);
    if (id is! String || id.isEmpty || router == null) {
      return const SizedBox.shrink();
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton.icon(
        onPressed: enabled
            ? () => router.push<void>(
                '${AppRoutes.adminCompanies}/${Uri.encodeComponent(id)}',
              )
            : null,
        icon: const Icon(Icons.business_outlined),
        label: const Text('Open company profile'),
      ),
    );
  }
}

String adminRecordLabel(Object? value) => switch (value) {
  null || '' => 'Not provided',
  'job_seeker' => 'Job Seeker',
  _ =>
    value
        .toString()
        .split('_')
        .map(
          (word) => word.isEmpty
              ? word
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' '),
};

String adminRecordDate(
  BuildContext context,
  Object? value, {
  bool time = true,
}) {
  final parsed = value is DateTime ? value : DateTime.tryParse('$value');
  if (parsed == null) return 'Not provided';
  final myt = parsed.toUtc().add(const Duration(hours: 8));
  final labels = MaterialLocalizations.of(context);
  final date = labels.formatShortDate(myt);
  if (!time) return date;
  return '$date · ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(myt))} MYT';
}

class AdminRecordAvatar extends StatefulWidget {
  const AdminRecordAvatar({
    super.key,
    required this.name,
    this.imageUrl,
    this.radius = 20,
  });

  final String name;
  final String? imageUrl;
  final double radius;

  @override
  State<AdminRecordAvatar> createState() => _AdminRecordAvatarState();
}

class _AdminRecordAvatarState extends State<AdminRecordAvatar> {
  bool _imageFailed = false;

  @override
  void didUpdateWidget(covariant AdminRecordAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) _imageFailed = false;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final imageUrl = widget.imageUrl?.trim() ?? '';
    final image = Uri.tryParse(imageUrl);
    final canLoadImage =
        !_imageFailed &&
        image != null &&
        const {'http', 'https'}.contains(image.scheme) &&
        image.hasAuthority;
    final words = widget.name
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty);
    final initials = words
        .take(2)
        .map((word) => word.characters.first.toUpperCase())
        .join();
    return Semantics(
      label: '${widget.name} profile photo',
      image: canLoadImage,
      child: CircleAvatar(
        radius: widget.radius,
        backgroundColor: colors.secondaryContainer,
        foregroundColor: colors.onSecondaryContainer,
        child: canLoadImage
            ? ClipOval(
                child: Image.network(
                  image.toString(),
                  width: widget.radius * 2,
                  height: widget.radius * 2,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) {
                    if (!_imageFailed) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) setState(() => _imageFailed = true);
                      });
                    }
                    return _AvatarInitials(initials: initials);
                  },
                ),
              )
            : _AvatarInitials(initials: initials),
      ),
    );
  }
}

class _AvatarInitials extends StatelessWidget {
  const _AvatarInitials({required this.initials});

  final String initials;

  @override
  Widget build(BuildContext context) =>
      Center(child: Text(initials.isEmpty ? '?' : initials));
}
