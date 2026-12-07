import 'package:flutter/material.dart';

import '../services/api.dart';
import '../services/player_session.dart';

/// Code + name. The TV's QR code opens this with the code already filled
/// in, so guests only type their name.
class JoinScreen extends StatefulWidget {
  const JoinScreen({super.key, this.initialCode});

  final String? initialCode;

  @override
  State<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends State<JoinScreen> {
  late final _code = TextEditingController(text: widget.initialCode);
  final _name = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Already joined this game on this phone (e.g. scanned the QR twice):
    // go straight back in as the same player.
    final code = widget.initialCode;
    if (code != null) {
      PlayerSession().read(code).then((saved) {
        if (saved.token != null && mounted) {
          Navigator.pushReplacementNamed(context, '/play/$code');
        }
      });
    }
  }

  Future<void> _join() async {
    final code = _code.text.trim().toUpperCase();
    final name = _name.text.trim();
    if (code.isEmpty || name.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await Api().gameExists(code)) {
        setState(() => _error = 'Aucune partie avec ce code.');
        return;
      }
      // The name is checked by the game itself when the player screen
      // sends "join" (it may already be taken).
      await PlayerSession().saveName(code, name);
      if (mounted) Navigator.pushReplacementNamed(context, '/play/$code');
    } catch (_) {
      setState(() => _error = 'Impossible de joindre le serveur.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Rejoindre')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: ListView(
            padding: const EdgeInsets.all(24),
            shrinkWrap: true,
            children: [
              TextField(
                controller: _code,
                textCapitalization: TextCapitalization.characters,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 32, letterSpacing: 8),
                decoration: const InputDecoration(labelText: 'Code de la partie'),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _name,
                autofocus: widget.initialCode != null,
                maxLength: 20,
                decoration: const InputDecoration(labelText: 'Ton nom'),
                onSubmitted: (_) => _join(),
              ),
              if (_error != null)
                Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _join,
                child: Text(_busy ? '...' : 'Jouer!'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
