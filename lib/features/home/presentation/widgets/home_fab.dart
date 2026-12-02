import 'package:flutter/material.dart';
import '../../../nfc/presentacion/add_bully_to_chip.dart';

class HomeFab extends StatefulWidget {
  final bool visible;
  final VoidCallback? onChipLinked;

  const HomeFab({super.key, required this.visible, this.onChipLinked});

  @override
  State<HomeFab> createState() => _HomeFabState();
}

class _HomeFabState extends State<HomeFab> with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final CurvedAnimation _pulseAnimation;

  static const Color _primaryGlowColor = Color.fromARGB(255, 255, 105, 0);
  static const Color _accentGlowColor = Color(0xFFFFD700);

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _pulseAnimation = CurvedAnimation(
      parent: _pulseController,
      curve: Curves.easeInOutSine,
    );

    if (widget.visible) {
      _pulseController.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant HomeFab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) {
      _pulseController.repeat(reverse: true);
    } else if (!widget.visible && oldWidget.visible) {
      _pulseController.stop();
      _pulseController.reset();
    }
  }

  @override
  void dispose() {
    _pulseAnimation.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.visible) return const SizedBox.shrink();

    final fabButton = FloatingActionButton.extended(
      onPressed: () async {
        print("🔘 ¡FAB PRESIONADO!");
        final result = await AddBullyToChip.mostrarDialogo(context);
        if (result == true) {
          widget.onChipLinked?.call();
        }
      },
      elevation: 0,
      highlightElevation: 2,
      icon: const Icon(Icons.nfc),
      label: const Text('Vincular Chip'),
      backgroundColor: const Color.fromARGB(255, 163, 68, 0),
      foregroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(
          color: _primaryGlowColor,
          width: 2,
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: AnimatedBuilder(
        animation: _pulseAnimation,
        child: fabButton,
        builder: (context, child) {
          final pulse = _pulseAnimation.value;
          final scale = 1.0 + (pulse * 0.04);

          return Transform.scale(
            scale: scale,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: _primaryGlowColor.withValues(
                      alpha: 0.40 + (pulse * 0.45),
                    ),
                    blurRadius: 10 + (pulse * 14),
                    spreadRadius: 1 + (pulse * 5),
                  ),
                  BoxShadow(
                    color: _accentGlowColor.withValues(
                      alpha: 0.15 + (pulse * 0.30),
                    ),
                    blurRadius: 16 + (pulse * 16),
                    spreadRadius: pulse * 3,
                  ),
                ],
              ),
              child: child,
            ),
          );
        },
      ),
    );
  }
}
