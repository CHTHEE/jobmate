import 'package:material_ui/material_ui.dart';

import 'loading_feedback.dart';
import 'responsive_layout.dart';

class LoadingOverlay extends StatelessWidget {
  final bool isLoading;
  final String message;
  final String? description;
  final String? note;
  final Widget child;
  final bool inline;

  const LoadingOverlay({
    super.key,
    required this.isLoading,
    required this.child,
    this.message = 'Please wait...',
    this.description,
    this.note,
    this.inline = false,
  });

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !isLoading,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: isLoading,
            child: ExcludeSemantics(
              excluding: isLoading && !inline,
              child: AbsorbPointer(absorbing: isLoading, child: child),
            ),
          ),
          if (isLoading && !inline) ...[
            const ModalBarrier(color: Colors.black54, dismissible: false),
            SafeArea(
              child: Center(
                child: Padding(
                  padding: ResponsiveLayout.pagePadding(context),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: SingleChildScrollView(
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const LoadingIndicator(),
                              const SizedBox(height: 16),
                              Semantics(
                                liveRegion: true,
                                child: Text(
                                  message,
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                              ),
                              if (description != null) ...[
                                const SizedBox(height: 12),
                                Text(description!, textAlign: TextAlign.center),
                              ],
                              if (note != null) ...[
                                const SizedBox(height: 12),
                                Text(
                                  note!,
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
