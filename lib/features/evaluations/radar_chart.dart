import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../shared/theme/jobmate_theme.dart';

enum RadarChartPresentation { compact, regular }

@immutable
class RadarChartCriterion {
  const RadarChartCriterion({
    required this.id,
    required this.label,
    required this.score,
    this.notObserved = false,
  }) : assert(score == null || (score >= 0 && score <= 5));

  final String id;
  final String label;
  final double? score;
  final bool notObserved;
}

List<Offset> radarVertices(int count, Offset center, double radius) {
  if (count < 3) return const [];
  return List.generate(count, (index) {
    final angle = -math.pi / 2 + (2 * math.pi * index / count);
    return center + Offset(math.cos(angle), math.sin(angle)) * radius;
  }, growable: false);
}

List<(int, int)> radarObservedEdges(List<RadarChartCriterion> criteria) {
  if (criteria.length < 2) return const [];
  final edges = <(int, int)>[];
  for (var index = 0; index < criteria.length; index++) {
    final next = (index + 1) % criteria.length;
    final currentObserved =
        !criteria[index].notObserved && criteria[index].score != null;
    final nextObserved =
        !criteria[next].notObserved && criteria[next].score != null;
    if (currentObserved && nextObserved) edges.add((index, next));
  }
  return edges;
}

String compactRadarLabel(RadarChartCriterion criterion) {
  final id = criterion.id.trim().toLowerCase();
  return switch (id) {
    'communication' => 'Comms',
    'responsibility' => 'Responsible',
    'professionalism' => 'Professional',
    'job_description_accuracy' => 'Job accuracy',
    'work_organization' => 'Organization',
    'fair_treatment' => 'Fairness',
    _ => criterion.label.trim(),
  };
}

class EvaluationRadarChart extends StatelessWidget {
  const EvaluationRadarChart({
    super.key,
    required this.criteria,
    this.presentation = RadarChartPresentation.regular,
    this.emptyMessage = 'Not enough comparable ratings for a radar chart.',
    this.height,
    this.showLegend = true,
    this.numberedLabels = false,
  });

  final List<RadarChartCriterion> criteria;
  final RadarChartPresentation presentation;
  final String emptyMessage;
  final double? height;

  /// Whether to display the additional numeric breakdown in compact layouts.
  final bool showLegend;

  /// Full skill names are the default for every axis. Set this explicitly
  /// only for a caller that intentionally uses an external numbered legend.
  final bool numberedLabels;

  @override
  Widget build(BuildContext context) {
    if (criteria.length < 3) {
      return Semantics(
        label: 'Soft skill profile unavailable',
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(emptyMessage, textAlign: TextAlign.center),
        ),
      );
    }
    final compact = presentation == RadarChartPresentation.compact;
    final semantics = criteria
        .map((criterion) {
          final value = criterion.notObserved
              ? 'Not Observed'
              : criterion.score == null
              ? 'Not rated'
              : '${criterion.score!.toStringAsFixed(2)} out of 5';
          return '${criterion.label}: $value';
        })
        .join(', ');
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Soft skill radar chart',
      value: semantics,
      readOnly: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
          final legend = numberedLabels || compact || box.maxWidth < 420 * scale;
          return RepaintBoundary(
            key: ValueKey(
              'radar-chart-${criteria.length}-${presentation.name}',
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: height ?? (compact ? 164 : 240),
                  width: double.infinity,
                  child: ExcludeSemantics(
                    child: CustomPaint(
                      painter: _RadarChartPainter(
                        criteria: criteria,
                        compact: compact,
                        numberedLabels: numberedLabels,
                        textStyle: Theme.of(context).textTheme.bodySmall,
                        textScale: scale,
                      ),
                    ),
                  ),
                ),
                if (legend && showLegend)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (index, criterion) in criteria.indexed)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text(
                              '${numberedLabels ? '${index + 1}. ' : ''}${criterion.label} · ${criterion.notObserved
                                  ? 'Not Observed'
                                  : criterion.score == null
                                  ? 'Not rated'
                                  : '${criterion.score!.toStringAsFixed(2)} / 5'}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _RadarChartPainter extends CustomPainter {
  const _RadarChartPainter({
    required this.criteria,
    required this.compact,
    required this.numberedLabels,
    required this.textStyle,
    required this.textScale,
  });

  final List<RadarChartCriterion> criteria;
  final bool compact;
  final bool numberedLabels;
  final TextStyle? textStyle;
  final double textScale;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    // Measure the actual axis names before choosing the radius. Compact
    // charts need more horizontal space for names than for numbered labels.
    final effectiveTextScale = textScale;
    final labelWidth = math.min(
      (numberedLabels ? 32.0 : (compact ? 108.0 : 132.0)) * effectiveTextScale,
      size.width * (numberedLabels ? .25 : .34),
    );
    final labelStyle = (textStyle ?? const TextStyle(fontSize: 12)).copyWith(
      color: JobMateTheme.heading,
      fontSize: (compact ? 11 : 12) * effectiveTextScale,
      height: 1.1,
    );
    final directions = radarVertices(criteria.length, Offset.zero, 1.0);
    final labels = <TextPainter>[];
    for (var index = 0; index < criteria.length; index++) {
      final direction = directions[index];
      labels.add(TextPainter(
        text: TextSpan(
          style: labelStyle,
          text: numberedLabels ? '${index + 1}' : criteria[index].label.trim(),
        ),
        textAlign: direction.dx.abs() < .2
            ? TextAlign.center
            : direction.dx > 0 ? TextAlign.left : TextAlign.right,
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.noScaling,
        maxLines: 3,
        ellipsis: '…',
      )..layout(maxWidth: labelWidth));
    }
    final gap = (compact ? 7.0 : 10.0) * effectiveTextScale;
    const inset = 3.0;
    var availableRadius = math.min(size.width, size.height) / 2 - inset;
    for (var index = 0; index < directions.length; index++) {
      final direction = directions[index];
      final label = labels[index];
      final vertical = direction.dx.abs() < .2;
      final horizontalSpace = size.width / 2 - inset -
          (vertical ? label.width / 2 : label.width + gap);
      final verticalSpace = size.height / 2 - inset -
          (vertical ? label.height + gap : label.height / 2);
      if (direction.dx.abs() > .0001) {
        availableRadius = math.min(availableRadius,
            horizontalSpace / direction.dx.abs());
      }
      if (direction.dy.abs() > .0001) {
        availableRadius = math.min(availableRadius,
            verticalSpace / direction.dy.abs());
      }
    }
    final radius = math.max(0.0, availableRadius);
    final vertices = radarVertices(criteria.length, center, radius);
    final gridPaint = Paint()
      ..color = JobMateTheme.divider
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var ring = 1; ring <= 5; ring++) {
      final factor = ring / 5;
      final path = Path()
        ..moveTo(
          center.dx + (vertices.first.dx - center.dx) * factor,
          center.dy + (vertices.first.dy - center.dy) * factor,
        );
      for (final vertex in vertices.skip(1)) {
        path.lineTo(
          center.dx + (vertex.dx - center.dx) * factor,
          center.dy + (vertex.dy - center.dy) * factor,
        );
      }
      canvas.drawPath(path..close(), gridPaint);
    }
    for (final vertex in vertices) {
      canvas.drawLine(center, vertex, gridPaint);
    }

    final complete = criteria.every(
      (criterion) => !criterion.notObserved && criterion.score != null,
    );
    final scorePoints = List<Offset?>.filled(criteria.length, null);
    for (var index = 0; index < criteria.length; index++) {
      final criterion = criteria[index];
      final score = criterion.notObserved ? null : criterion.score;
      if (score == null) continue;
      final factor = score.clamp(0, 5) / 5;
      scorePoints[index] =
          center + (vertices[index] - center) * factor.toDouble();
    }
    if (complete) {
      final observedPoints = scorePoints.cast<Offset>();
      final path = Path()
        ..moveTo(observedPoints.first.dx, observedPoints.first.dy);
      for (final point in observedPoints.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      path.close();
      canvas.drawPath(
        path,
        Paint()
          ..color = JobMateTheme.teal.withValues(alpha: .18)
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = JobMateTheme.teal
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    } else {
      final partialFill = Paint()
        ..color = JobMateTheme.teal.withValues(alpha: .12)
        ..style = PaintingStyle.fill;
      final partialLine = Paint()
        ..color = JobMateTheme.teal
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2;
      for (final edge in radarObservedEdges(criteria)) {
        final first = scorePoints[edge.$1]!;
        final second = scorePoints[edge.$2]!;
        canvas.drawPath(
          Path()
            ..moveTo(center.dx, center.dy)
            ..lineTo(first.dx, first.dy)
            ..lineTo(second.dx, second.dy)
            ..close(),
          partialFill,
        );
        canvas.drawLine(first, second, partialLine);
      }
    }
    final markerPaint = Paint()
      ..color = JobMateTheme.darkTeal
      ..style = PaintingStyle.fill;
    for (final point in scorePoints.whereType<Offset>()) {
      canvas.drawCircle(point, compact ? 3 : 4, markerPaint);
    }

    final unavailablePaint = Paint()
      ..color = JobMateTheme.body
      ..style = PaintingStyle.stroke
      ..strokeWidth = compact ? 1.4 : 1.8;
    for (var index = 0; index < criteria.length; index++) {
      if (!criteria[index].notObserved) continue;
      final point = center + (vertices[index] - center) * .9;
      final markerRadius = compact ? 4.0 : 5.0;
      canvas.drawCircle(point, markerRadius, unavailablePaint);
      canvas.drawLine(
        point + Offset(-markerRadius * .65, -markerRadius * .65),
        point + Offset(markerRadius * .65, markerRadius * .65),
        unavailablePaint,
      );
    }

    for (var index = 0; index < criteria.length; index++) {
      final direction = directions[index];
      final anchor = vertices[index];
      final painter = labels[index];
      final vertical = direction.dx.abs() < .2;
      var left = vertical
          ? anchor.dx - painter.width / 2
          : direction.dx > 0
              ? anchor.dx + gap
              : anchor.dx - gap - painter.width;
      var top = vertical
          ? direction.dy < 0
              ? anchor.dy - gap - painter.height
              : anchor.dy + gap
          : anchor.dy - painter.height / 2;
      left = left.clamp(0.0, math.max(0.0, size.width - painter.width));
      top = top.clamp(0.0, math.max(0.0, size.height - painter.height));
      painter.paint(canvas, Offset(left, top));
      painter.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _RadarChartPainter oldDelegate) {
    if (oldDelegate.numberedLabels != numberedLabels ||
        oldDelegate.compact != compact ||
        oldDelegate.textStyle != textStyle ||
        oldDelegate.textScale != textScale ||
        oldDelegate.criteria.length != criteria.length) {
      return true;
    }
    for (var index = 0; index < criteria.length; index++) {
      final before = oldDelegate.criteria[index];
      final after = criteria[index];
      if (before.id != after.id ||
          before.label != after.label ||
          before.score != after.score ||
          before.notObserved != after.notObserved) {
        return true;
      }
    }
    return false;
  }
}
