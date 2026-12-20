import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/theme/app_theme.dart';

class SosPanicButton extends StatefulWidget {
  final Future<void> Function() onTrigger;

  const SosPanicButton({
    super.key,
    required this.onTrigger,
  });

  @override
  State<SosPanicButton> createState() => _SosPanicButtonState();
}

class _SosPanicButtonState extends State<SosPanicButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  bool _isHolding = false;
  bool _isTriggering = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000), // Exactly 2 seconds
    );

    _controller.addStatusListener((status) async {
      if (status == AnimationStatus.completed && !_isTriggering) {
        _isTriggering = true;
        await HapticFeedback.heavyImpact();
        await widget.onTrigger();
        if (mounted) {
          _controller.reset();
          setState(() {
            _isHolding = false;
            _isTriggering = false;
          });
        }
      }
    });

    _controller.addListener(() {
      // Haptic bump at 1.0s (50% progress)
      if (_controller.value >= 0.5 && _controller.value < 0.55) {
        HapticFeedback.mediumImpact();
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onPressStart() {
    if (_isTriggering) return;
    HapticFeedback.lightImpact();
    setState(() => _isHolding = true);
    _controller.forward();
  }

  void _onPressEnd() {
    if (_isTriggering) return;
    if (_controller.status != AnimationStatus.completed) {
      _controller.reverse();
      setState(() => _isHolding = false);
    }
  }

  Future<void> _confirmAndTriggerOnTap() async {
    if (_isTriggering) return;
    unawaited(HapticFeedback.selectionClick());
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: AppTheme.sosRed),
        ),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: AppTheme.sosRed),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Send Emergency SOS?',
                style: TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: const Text(
          'This immediately sends an SOS emergency alert with your live GPS location to all family members. (Tip: you can also press & hold the SOS button for 2 seconds to trigger directly.)',
          style: TextStyle(color: AppTheme.textSecondary, fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: AppTheme.textMuted)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.sosRed,
              foregroundColor: Colors.white,
            ),
            child: const Text('SEND SOS'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted && !_isTriggering) {
      setState(() => _isTriggering = true);
      await HapticFeedback.heavyImpact();
      await widget.onTrigger();
      if (mounted) {
        setState(() {
          _isHolding = false;
          _isTriggering = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _confirmAndTriggerOnTap,
      onLongPressStart: (_) => _onPressStart(),
      onLongPressEnd: (_) => _onPressEnd(),
      onLongPressCancel: _onPressEnd,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final progress = _controller.value;

          return Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: AppTheme.sosRed.withOpacity(_isHolding ? 0.6 : 0.25),
                  blurRadius: _isHolding ? 16 : 8,
                  spreadRadius: _isHolding ? 4 : 1,
                ),
              ],
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Circular Progress Ring Indicator
                SizedBox(
                  width: 58,
                  height: 58,
                  child: CircularProgressIndicator(
                    value: progress,
                    strokeWidth: 4.0,
                    valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                    backgroundColor: AppTheme.sosRedDark,
                  ),
                ),

                // Center SOS Button Body
                Container(
                  width: 48,
                  height: 48,
                  decoration: const BoxDecoration(
                    color: AppTheme.sosRed,
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: _isTriggering
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                            ),
                          )
                        : const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                'SOS',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 13.5,
                                  letterSpacing: 0.8,
                                  height: 1.0,
                                ),
                              ),
                              SizedBox(height: 1),
                              Text(
                                'TAP/HOLD',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 6.5,
                                  height: 1.0,
                                ),
                              ),
                            ],
                          ),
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

