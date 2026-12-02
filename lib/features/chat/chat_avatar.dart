import 'package:material_ui/material_ui.dart';

import '../../shared/theme/jobmate_theme.dart';

class ChatAvatar extends StatelessWidget {
  const ChatAvatar(
    this.name, {
    super.key,
    this.group = false,
    this.radius = 20,
    this.avatarUrl,
  });

  final String name;
  final bool group;
  final double radius;
  final String? avatarUrl;

  @override
  Widget build(BuildContext context) {
    final words = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    final initials = words.isEmpty
        ? '?'
        : (words.length == 1
                  ? words.first.characters.take(2).toString()
                  : '${words.first.characters.first}${words.last.characters.first}')
              .toUpperCase();
    return CircleAvatar(
      radius: radius,
      backgroundColor: JobMateTheme.teal100,
      foregroundColor: JobMateTheme.darkTeal,
      foregroundImage: avatarUrl == null ? null : NetworkImage(avatarUrl!),
      onForegroundImageError: avatarUrl == null ? null : (_, _) {},
      child: group
          ? Icon(Icons.group_outlined, size: radius)
          : FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  initials,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: radius * .7,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
    );
  }
}
