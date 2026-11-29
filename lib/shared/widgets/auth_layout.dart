import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import 'auth_style.dart';
import 'mobile_back_action.dart';
import 'responsive_layout.dart';
import 'public_product_intro.dart';
import '../theme/jobmate_theme.dart';
import '../navigation/app_routes.dart';

class AuthLayout extends StatelessWidget {
  final Widget child;
  final bool branded;
  final bool showMobileBackButton;
  final double contentMaxWidth;
  final bool showRegistrationLink;

  const AuthLayout({
    super.key,
    required this.child,
    this.branded = false,
    this.showMobileBackButton = false,
    this.contentMaxWidth = 384,
    this.showRegistrationLink = false,
  });

  @override
  Widget build(BuildContext context) {
    if (!branded) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final padding = ResponsiveLayout.pagePaddingForWidth(
            constraints.maxWidth,
          );
          return SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: SingleChildScrollView(
                child: Padding(
                  padding: padding,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: child,
                  ),
                ),
              ),
            ),
          );
        },
      );
    }
    return Theme(
      data: AuthStyle.theme(context),
      child: Material(
        color: JobMateTheme.background,
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) {
              final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
              final wide =
                  contentMaxWidth <= 480 && box.maxWidth >= 1000 * textScale;
              final prioritizeForm =
                  textScale >= 1.4 || MediaQuery.sizeOf(context).height < 640;
              final padding = box.maxWidth < 600 ? 20.0 : 40.0;
              final form = Container(
                padding: EdgeInsets.all(wide ? 32 : 24),
                decoration: BoxDecoration(
                  color: JobMateTheme.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: JobMateTheme.divider),
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: contentMaxWidth),
                  child: child,
                ),
              );
              return SingleChildScrollView(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1440),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: padding,
                        vertical: 24,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (box.maxWidth < 600 * textScale)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    if (showMobileBackButton && !kIsWeb) ...[
                                      const MobileBackAction(),
                                      const SizedBox(width: 8),
                                    ],
                                    const Expanded(child: AuthWordmark()),
                                  ],
                                ),
                                if (showRegistrationLink)
                                  Align(
                                    alignment: AlignmentDirectional.centerEnd,
                                    child: TextButton(
                                      onPressed: () =>
                                          context.push<void>(AppRoutes.signUp),
                                      child: const Text('Create account'),
                                    ),
                                  ),
                              ],
                            )
                          else
                            Row(
                              children: [
                                if (showMobileBackButton && !kIsWeb) ...[
                                  const MobileBackAction(),
                                  const SizedBox(width: 8),
                                ],
                                const Expanded(child: AuthWordmark()),
                                if (showRegistrationLink)
                                  TextButton(
                                    onPressed: () =>
                                        context.push<void>(AppRoutes.signUp),
                                    child: const Text('Create account'),
                                  ),
                              ],
                            ),
                          SizedBox(height: wide ? 56 : JobMateTheme.space16),
                          if (wide)
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Expanded(
                                  flex: 6,
                                  child: PublicProductIntro(),
                                ),
                                const SizedBox(width: 56),
                                Expanded(flex: 4, child: form),
                              ],
                            )
                          else
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (!prioritizeForm) ...[
                                  const PublicProductIntro(compact: true),
                                  const SizedBox(height: JobMateTheme.space16),
                                ],
                                Center(child: form),
                                if (prioritizeForm) ...[
                                  const SizedBox(height: JobMateTheme.space24),
                                  const PublicProductIntro(compact: true),
                                ],
                              ],
                            ),
                          SizedBox(height: wide ? 56 : 32),
                          const Divider(height: 1),
                          const PublicProductFeatures(),
                          const Divider(height: 1),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 20),
                            child: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 24,
                              runSpacing: 12,
                              children: [
                                const Text(
                                  'JobMate · Recruitment and workforce management',
                                  style: JobMateTheme.metadata,
                                ),
                                Wrap(
                                  spacing: 12,
                                  children: [
                                    TextButton(
                                      onPressed: () =>
                                          context.push<void>(AppRoutes.terms),
                                      child: const Text('Terms'),
                                    ),
                                    TextButton(
                                      onPressed: () =>
                                          context.push<void>(AppRoutes.privacy),
                                      child: const Text('Privacy'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
