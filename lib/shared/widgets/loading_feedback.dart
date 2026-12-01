import 'package:material_ui/material_ui.dart';

import '../theme/jobmate_theme.dart';

/// The standard indicator for an indeterminate read or action.
class LoadingIndicator extends StatelessWidget {
  const LoadingIndicator({
    super.key,
    this.label,
    this.compact = false,
    this.color,
  });

  final String? label;
  final bool compact;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      liveRegion: label != null,
      child: SizedBox.square(
        dimension: compact ? 16 : 28,
        child: CircularProgressIndicator(
          color: color,
          strokeWidth: compact ? 2 : 3,
          value: reducedMotion ? .25 : null,
          semanticsLabel: label,
          semanticsValue: reducedMotion ? '' : null,
        ),
      ),
    );
  }
}

/// Initial destination loading with bounded and scrollable layout support.
class PageLoading extends StatelessWidget {
  const PageLoading({super.key, required this.label, this.leading});

  final String label;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SizedBox(
          width: constraints.hasBoundedWidth
              ? constraints.maxWidth
              : MediaQuery.sizeOf(context).width,
          height: constraints.hasBoundedHeight ? constraints.maxHeight : 240,
          child: ColoredBox(
            color: JobMateTheme.background,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Semantics(
                  label: label,
                  liveRegion: true,
                  excludeSemantics: true,
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(JobMateTheme.space24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          LoadingIndicator(
                            label: label,
                            color: JobMateTheme.darkTeal,
                          ),
                          const SizedBox(height: JobMateTheme.space16),
                          Text(
                            '$label...',
                            style: Theme.of(context).textTheme.titleMedium,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (leading != null)
                  Align(
                    alignment: AlignmentDirectional.topStart,
                    child: leading,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A message and indicator for a card or dialog that is waiting for data.
class LoadingStatus extends StatelessWidget {
  const LoadingStatus({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    liveRegion: true,
    excludeSemantics: true,
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(JobMateTheme.space8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const LoadingIndicator(),
            const SizedBox(height: JobMateTheme.space8),
            Text(label, textAlign: TextAlign.center),
          ],
        ),
      ),
    ),
  );
}

/// Non-blocking feedback for background work or an inline action.
class LoadingProgress extends StatelessWidget {
  const LoadingProgress({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: label,
      liveRegion: true,
      excludeSemantics: true,
      child: LinearProgressIndicator(
        minHeight: 2,
        value: reducedMotion ? .25 : null,
      ),
    );
  }
}
