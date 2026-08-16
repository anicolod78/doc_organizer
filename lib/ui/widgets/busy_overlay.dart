import 'package:flutter/material.dart';

/// Copre la schermata durante le operazioni lunghe (import, filtri, PDF).
///
/// Le rielaborazioni girano in un isolate, ma modificano i file che la
/// schermata sta mostrando: bloccare l'interazione evita che l'utente avvii una
/// seconda operazione sugli stessi file.
class BusyOverlay extends StatelessWidget {
  const BusyOverlay({super.key, required this.message, required this.child});

  /// Testo dell'operazione in corso; `null` disattiva l'overlay.
  final String? message;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final message = this.message;
    return Stack(
      children: [
        child,
        if (message != null)
          Positioned.fill(
            child: AbsorbPointer(
              child: ColoredBox(
                color: Colors.black54,
                child: Center(
                  child: Card(
                    margin: const EdgeInsets.symmetric(horizontal: 48),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 16),
                          Text(
                            message,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
