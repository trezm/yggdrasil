import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

/// A round avatar showing the user's initials, with their avatar image on
/// top when [ReviewUser.avatarUrl] is set and loads. A failing image (offline,
/// tests) leaves the initials visible and reports nothing.
class UserAvatar extends StatelessWidget {
  const UserAvatar({super.key, required this.user, this.size = 22});

  final ReviewUser user;
  final double size;

  /// Up to two letters from the login: `jlee` → `JL`, `mara-k` → `MK`.
  static String initialsOf(String login) {
    final parts = login
        .split(RegExp(r'[-_.\s]+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) {
      final p = parts.single;
      return p.substring(0, p.length < 2 ? p.length : 2).toUpperCase();
    }
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final url = user.avatarUrl;
    return ExcludeSemantics(
      child: CircleAvatar(
        radius: size / 2,
        backgroundColor: scheme.secondaryContainer,
        foregroundImage: url == null ? null : NetworkImage(url),
        onForegroundImageError: url == null ? null : (_, _) {},
        child: Text(
          initialsOf(user.login),
          style: TextStyle(
            fontSize: size * 0.4,
            fontWeight: FontWeight.w600,
            color: scheme.onSecondaryContainer,
          ),
        ),
      ),
    );
  }
}

/// "just now", "5 min ago", "3 h ago", "yesterday", "4 days ago", or a date.
String formatRelativeTime(DateTime time, DateTime now) {
  final d = now.difference(time);
  if (d.inSeconds < 60) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  if (d.inDays == 1) return 'yesterday';
  if (d.inDays < 30) return '${d.inDays} days ago';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final local = time.toLocal();
  final year = local.year == now.year ? '' : ' ${local.year}';
  return '${months[local.month - 1]} ${local.day}$year';
}
