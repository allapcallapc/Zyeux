import 'package:flutter/material.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('👀', textAlign: TextAlign.center, style: TextStyle(fontSize: 72)),
                Text('Zyeux',
                    textAlign: TextAlign.center, style: Theme.of(context).textTheme.displayMedium),
                const Text('À qui sont ces yeux?', textAlign: TextAlign.center),
                const SizedBox(height: 32),
                FilledButton(
                  onPressed: () => Navigator.pushNamed(context, '/join'),
                  child: const Text('Rejoindre une partie'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => Navigator.pushNamed(context, '/admin'),
                  child: const Text('Animer (hôte)'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
