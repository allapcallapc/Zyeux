import 'dart:async';

import 'package:flutter/material.dart';

/// Seconds left until [endsAt], ticking down on this device's clock.
class Countdown extends StatefulWidget {
  const Countdown({super.key, required this.endsAt, this.size = 48});

  final DateTime endsAt;
  final double size;

  @override
  State<Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<Countdown> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.endsAt.difference(DateTime.now());
    final seconds = left.isNegative ? 0 : (left.inMilliseconds / 1000).ceil();
    return CircleAvatar(
      radius: widget.size / 2,
      backgroundColor: Theme.of(context).colorScheme.secondary,
      child: Text(
        '$seconds',
        style: TextStyle(fontSize: widget.size * 0.45, fontWeight: FontWeight.bold, color: Colors.white),
      ),
    );
  }
}
