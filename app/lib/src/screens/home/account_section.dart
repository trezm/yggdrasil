import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

import '../../app/app_services.dart';
import '../../auth/auth_controller.dart';
import '../../auth/sign_in_dialog.dart';
import '../../widgets/common/user_avatar.dart';

/// The account area of the home screen's top bar: who is signed in and how,
/// or a "Sign in" button.
class AccountSection extends StatelessWidget {
  const AccountSection({super.key});

  @override
  Widget build(BuildContext context) {
    final services = AppScope.of(context);
    final auth = services.auth;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: auth,
      builder: (context, _) => switch (auth.status) {
        AuthStatus.resolving => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
            Text('Checking sign-in…', style: theme.textTheme.bodySmall),
          ],
        ),
        AuthStatus.signedOut => FilledButton.icon(
          icon: const Icon(Icons.login, size: 16),
          label: const Text('Sign in'),
          onPressed: () =>
              showSignInDialog(context, auth: auth, openUrl: services.openUrl),
        ),
        AuthStatus.signedIn => MenuAnchor(
          menuChildren: [
            MenuItemButton(
              leadingIcon: const Icon(Icons.switch_account_outlined, size: 16),
              onPressed: () => showSignInDialog(
                context,
                auth: auth,
                openUrl: services.openUrl,
              ),
              child: const Text('Switch account…'),
            ),
            MenuItemButton(
              leadingIcon: const Icon(Icons.logout, size: 16),
              onPressed: auth.signOut,
              child: const Text('Sign out'),
            ),
          ],
          builder: (context, menu, _) => InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => menu.isOpen ? menu.close() : menu.open(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  UserAvatar(
                    user: ReviewUser(
                      login: auth.user?.login ?? '?',
                      avatarUrl: auth.user?.avatarUrl,
                    ),
                    size: 24,
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        auth.user?.login ?? 'Signed in (not verified)',
                        style: theme.textTheme.labelLarge,
                      ),
                      Text(
                        'via ${auth.source?.label ?? 'GitHub'}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                  const Icon(Icons.arrow_drop_down, size: 18),
                ],
              ),
            ),
          ),
        ),
      },
    );
  }
}
