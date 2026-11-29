import 'package:material_ui/material_ui.dart';

import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/app_workspace.dart';

/// Keeps independent sections mounted while only the active section occupies space.
class AccountSectionStack extends StatelessWidget {
  const AccountSectionStack({
    super.key,
    required this.index,
    required this.children,
  });
  final int index;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (position, child) in children.indexed)
        TickerMode(
          enabled: position == index,
          child: Offstage(
            offstage: position != index,
            child: ExcludeFocus(excluding: position != index, child: child),
          ),
        ),
    ],
  );
}

class AccountIdentityHeader extends StatelessWidget {
  const AccountIdentityHeader({
    super.key,
    required this.name,
    required this.email,
    required this.role,
    required this.status,
    this.avatarUrl,
    this.verification,
    this.memberSince,
    this.onChangePhoto,
  });
  final String name, email, role, status;
  final String? avatarUrl, verification;
  final DateTime? memberSince;
  final VoidCallback? onChangePhoto;

  @override
  Widget build(BuildContext context) {
    final placeholder = CircleAvatar(
      radius: 32,
      backgroundColor: JobMateTheme.teal100,
      child: Text(
        name.trim().isEmpty ? 'U' : name.trim().characters.first.toUpperCase(),
        style: Theme.of(context).textTheme.titleLarge
            ?.copyWith(color: JobMateTheme.darkTeal),
      ),
    );
    final photo = Tooltip(
      message: onChangePhoto == null ? 'Profile photo' : 'Change profile photo',
      child: Semantics(
        button: onChangePhoto != null,
        label: 'Profile photo',
        child: InkWell(
          onTap: onChangePhoto,
          customBorder: const CircleBorder(),
          child: SizedBox.square(
            dimension: 72,
            child: Stack(
              children: [
                Positioned.fill(
                  child: avatarUrl == null || avatarUrl!.isEmpty
                      ? placeholder
                      : ClipOval(
                          child: Image.network(
                            avatarUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => placeholder,
                          ),
                        ),
                ),
                if (onChangePhoto != null)
                  const Positioned(
                    right: 0,
                    bottom: 0,
                    child: CircleAvatar(
                      radius: 12,
                      backgroundColor: JobMateTheme.darkTeal,
                      child: Icon(
                        Icons.camera_alt_outlined,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name.isEmpty ? 'Personal profile' : name,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: JobMateTheme.space4),
        SelectableText(
          email,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: JobMateTheme.secondary),
        ),
        const SizedBox(height: JobMateTheme.space8),
        Wrap(
          spacing: JobMateTheme.space12,
          runSpacing: JobMateTheme.space4,
          children: [
            Text(
              role,
              style: JobMateTheme.controlText.copyWith(
                color: JobMateTheme.heading,
              ),
            ),
            Text(
              status,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: JobMateTheme.secondary),
            ),
            if (verification != null)
              Text(
                verification!,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
          ],
        ),
        if (memberSince != null) ...[
          const SizedBox(height: JobMateTheme.space4),
          Text(
            'Member since ${MaterialLocalizations.of(context).formatMediumDate(memberSince!.toLocal())}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
    return WorkspaceCard(
      variant: WorkspaceCardVariant.summary,
      child: LayoutBuilder(
        builder: (context, box) =>
            box.maxWidth < 420 * MediaQuery.textScalerOf(context).scale(14) / 14
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [photo, const SizedBox(height: 12), identity],
              )
            : Row(
                children: [
                  photo,
                  const SizedBox(width: 16),
                  Expanded(child: identity),
                ],
              ),
      ),
    );
  }
}
