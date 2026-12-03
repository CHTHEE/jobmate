import 'package:material_ui/material_ui.dart';

import '../../shared/theme/jobmate_theme.dart';
import 'admin_record_presentation.dart';

enum _CompanyDetailSection { overview, reputation, management }

/// Presentation only. The owning CompanyManagementPage supplies authorized
/// content, refresh callbacks and mutation state through its existing gateways.
class CompanyDetailsDialog extends StatefulWidget {
  const CompanyDetailsDialog({
    super.key,
    required this.companyName,
    required this.overview,
    required this.reputation,
    required this.management,
    required this.loading,
    required this.busy,
    this.unavailable,
    this.showManagement = true,
  });

  final String companyName;
  final List<Widget> overview;
  final List<Widget>? reputation;
  final List<Widget> management;
  final bool loading;
  final bool busy;
  final Widget? unavailable;
  final bool showManagement;

  @override
  State<CompanyDetailsDialog> createState() => _CompanyDetailsDialogState();
}

class _CompanyDetailsDialogState extends State<CompanyDetailsDialog> {
  _CompanyDetailSection _section = _CompanyDetailSection.overview;
  // Each tab owns a bucket. Scroll and expansion widgets use distinct keys.
  final _buckets = {
    for (final section in _CompanyDetailSection.values)
      section: PageStorageBucket(),
  };
  final _controllers = {
    for (final section in _CompanyDetailSection.values)
      section: ScrollController(),
  };

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final contentHeight = (size.height * .60).clamp(80.0, 520.0).toDouble();
    final sections = <_CompanyDetailSection, String>{
      _CompanyDetailSection.overview: 'Overview',
      if (widget.reputation != null)
        _CompanyDetailSection.reputation: 'Reputation & Safety',
      if (widget.showManagement) _CompanyDetailSection.management: 'Management',
    };
    final items = sections.keys.toList();
    final selected = sections.containsKey(_section)
        ? _section
        : _CompanyDetailSection.overview;
    final fields = switch (selected) {
      _CompanyDetailSection.overview => widget.overview,
      _CompanyDetailSection.reputation => widget.reputation ?? const <Widget>[],
      _CompanyDetailSection.management => widget.management,
    };

    return PopScope(
      canPop: !widget.busy,
      child: AlertDialog(
        title: Row(
          children: [
            AdminRecordAvatar(name: widget.companyName),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                widget.companyName,
                style: theme.textTheme.titleLarge,
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 700,
          height: contentHeight,
          child: widget.loading
              ? const Center(child: CircularProgressIndicator())
              : widget.unavailable ??
                    DefaultTabController(
                      key: ValueKey(items.length),
                      length: items.length,
                      initialIndex: items.indexOf(selected),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          IgnorePointer(
                            ignoring: widget.busy,
                            child: TabBar(
                              key: const ValueKey('company-detail-sections'),
                              isScrollable: true,
                              tabAlignment: TabAlignment.start,
                              tabs: [
                                for (final label in sections.values)
                                  Tab(text: label),
                              ],
                              onTap: (index) => setState(() {
                                _section = items[index];
                              }),
                            ),
                          ),
                          Expanded(
                            child: PageStorage(
                              key: ValueKey(selected),
                              bucket: _buckets[selected]!,
                              child: SingleChildScrollView(
                                key: PageStorageKey((
                                  'company-detail-scroll',
                                  selected,
                                )),
                                controller: _controllers[selected],
                                primary: false,
                                padding: const EdgeInsets.only(
                                  top: JobMateTheme.space12,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: fields,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
        ),
        actions: [
          TextButton(
            onPressed: widget.busy ? null : () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
