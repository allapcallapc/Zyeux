import 'dart:math' as math;

import 'package:flutter/material.dart';

/// One circle of a [VennDiagram].
class VennSet {
  const VennSet({required this.name, required this.members, required this.color});

  final String name;
  final Set<String> members;
  final Color color;
}

/// 1 to 3 overlapping circles, each person's name written in the zone of
/// the groups they're in. More than 3 groups can't be drawn readably: the
/// caller shows something else.
class VennDiagram extends StatelessWidget {
  const VennDiagram({super.key, required this.sets, this.person});

  static const maxSets = 3;

  final List<VennSet> sets;

  /// How to show a person in their zone (their eyes...); null: their name.
  final Widget Function(String name)? person;

  /// Circle centers and radius in a box of [side] x [side * heightRatio].
  static ({List<Offset> centers, double radius}) layout(int n, double side) {
    final r = side * 0.27;
    return switch (n) {
      1 => (centers: [Offset(side * 0.5, side * 0.32)], radius: r),
      2 => (centers: [Offset(side * 0.36, side * 0.32), Offset(side * 0.64, side * 0.32)], radius: r),
      _ => (
          centers: [Offset(side * 0.37, side * 0.3), Offset(side * 0.63, side * 0.3), Offset(side * 0.5, side * 0.52)],
          radius: r,
        ),
    };
  }

  static double heightRatio(int n) => n == 3 ? 0.84 : 0.64;

  @override
  Widget build(BuildContext context) {
    final n = sets.length.clamp(1, maxSets);
    return LayoutBuilder(builder: (context, box) {
      final side = math.min(box.maxWidth, 520.0);
      final height = side * heightRatio(n);
      final geo = layout(n, side);
      final zones = _zones(geo.centers, geo.radius, side, height);
      final everyoneByZone = <int, List<String>>{};
      final allNames = {for (final s in sets) ...s.members};
      for (final name in allNames) {
        var mask = 0;
        for (var i = 0; i < n; i++) {
          if (sets[i].members.contains(name)) mask |= 1 << i;
        }
        everyoneByZone.putIfAbsent(mask, () => []).add(name);
      }
      final groupCenter = geo.centers.reduce((a, b) => a + b) / geo.centers.length.toDouble();
      return Center(
        child: SizedBox(
          width: side,
          height: height,
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(child: CustomPaint(painter: _CirclesPainter(geo.centers, geo.radius, sets))),
            // Each group's name, just outside its circle, away from the others.
            for (var i = 0; i < n; i++)
              _label(
                _outside(geo.centers[i], geo.radius, n == 1 ? geo.centers[i] - const Offset(0, 1) : groupCenter),
                Text(sets[i].name,
                    style: TextStyle(color: sets[i].color, fontWeight: FontWeight.bold, fontSize: 15)),
              ),
            for (final entry in everyoneByZone.entries)
              if (zones[entry.key] case final at?)
                _label(
                  at,
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: geo.radius * (entry.key.bitCount() > 1 ? 0.8 : 1.1)),
                    child: _zone(entry.value..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()))),
                  ),
                ),
          ]),
        ),
      );
    });
  }

  Widget _zone(List<String> names) {
    final show = person;
    if (show == null) {
      return Text(_names(names), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, height: 1.25));
    }
    const max = 6;
    final shown = names.length <= max ? names : names.take(max - 1).toList();
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final n in shown) Tooltip(message: n, child: show(n)),
        if (shown.length < names.length)
          Text('+${names.length - shown.length}', style: const TextStyle(fontSize: 12)),
      ],
    );
  }

  /// At most 6 names, then "+N".
  static String _names(List<String> names) =>
      names.length <= 6 ? names.join('\n') : '${names.take(5).join('\n')}\n+${names.length - 5}';

  /// A point just outside [center]'s circle, on the side away from [from].
  static Offset _outside(Offset center, double r, Offset from) {
    var d = center - from;
    if (d.distance < 1e-6) d = const Offset(0, -1);
    return center + d / d.distance * (r + 16);
  }

  static Widget _label(Offset at, Widget child) => Positioned(
        left: at.dx,
        top: at.dy,
        child: FractionalTranslation(translation: const Offset(-0.5, -0.5), child: child),
      );

  /// Where to write each zone's names: the middle of the zone (sampled on a
  /// grid). Key: bit i set = inside circle i.
  static Map<int, Offset> _zones(List<Offset> centers, double r, double w, double h) {
    final sums = <int, Offset>{};
    final counts = <int, int>{};
    const steps = 70;
    for (var yi = 0; yi < steps; yi++) {
      for (var xi = 0; xi < steps; xi++) {
        final p = Offset(w * (xi + 0.5) / steps, h * (yi + 0.5) / steps);
        var mask = 0;
        for (var i = 0; i < centers.length; i++) {
          if ((p - centers[i]).distance <= r) mask |= 1 << i;
        }
        if (mask == 0) continue;
        sums[mask] = (sums[mask] ?? Offset.zero) + p;
        counts[mask] = (counts[mask] ?? 0) + 1;
      }
    }
    return {for (final m in sums.keys) m: sums[m]! / counts[m]!.toDouble()};
  }
}

extension on int {
  int bitCount() {
    var n = this, c = 0;
    while (n > 0) {
      c += n & 1;
      n >>= 1;
    }
    return c;
  }
}

class _CirclesPainter extends CustomPainter {
  _CirclesPainter(this.centers, this.radius, this.sets);

  final List<Offset> centers;
  final double radius;
  final List<VennSet> sets;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < centers.length; i++) {
      canvas.drawCircle(centers[i], radius, Paint()..color = sets[i].color.withValues(alpha: 0.16));
    }
    for (var i = 0; i < centers.length; i++) {
      canvas.drawCircle(
        centers[i],
        radius,
        Paint()
          ..color = sets[i].color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
    }
  }

  @override
  bool shouldRepaint(_CirclesPainter old) => true;
}
