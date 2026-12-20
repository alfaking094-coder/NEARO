import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';

enum ButtonVariant { primary, secondary, outline, danger }

class AppButton extends StatelessWidget {
  final String text;
  final VoidCallback? onPressed;
  final bool isLoading;
  final ButtonVariant variant;
  final IconData? icon;
  final double? width;
  final double height;

  const AppButton({
    super.key,
    required this.text,
    required this.onPressed,
    this.isLoading = false,
    this.variant = ButtonVariant.primary,
    this.icon,
    this.width,
    this.height = 52.0, // Touch ergonomics: >= 48dp minimum
  });

  @override
  Widget build(BuildContext context) {
    final isEnabled = onPressed != null && !isLoading;

    Color? backgroundColor;
    Color textColor = Colors.white;
    BorderSide borderSide = BorderSide.none;
    Gradient? gradient;

    switch (variant) {
      case ButtonVariant.primary:
        gradient = isEnabled
            ? const LinearGradient(
                colors: [AppTheme.copper, AppTheme.terracotta],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              )
            : null;
        backgroundColor = isEnabled ? null : AppTheme.surfaceElevated;
        textColor = isEnabled ? Colors.white : AppTheme.textMuted;
        break;
      case ButtonVariant.secondary:
        backgroundColor = isEnabled ? AppTheme.surfaceElevated : AppTheme.surface;
        textColor = isEnabled ? AppTheme.textPrimary : AppTheme.textMuted;
        borderSide = const BorderSide(color: AppTheme.surfaceBorder);
        break;
      case ButtonVariant.outline:
        backgroundColor = Colors.transparent;
        textColor = isEnabled ? AppTheme.copperLight : AppTheme.textMuted;
        borderSide = BorderSide(
          color: isEnabled ? AppTheme.copper.withOpacity(0.5) : AppTheme.surfaceBorder,
        );
        break;
      case ButtonVariant.danger:
        backgroundColor = isEnabled ? AppTheme.sosRed : AppTheme.surfaceElevated;
        textColor = Colors.white;
        break;
    }

    return Container(
      width: width ?? double.infinity,
      height: height,
      decoration: BoxDecoration(
        color: backgroundColor,
        gradient: gradient,
        borderRadius: BorderRadius.circular(14),
        border: borderSide != BorderSide.none ? Border.all(color: borderSide.color) : null,
        boxShadow: variant == ButtonVariant.primary && isEnabled
            ? [
                BoxShadow(
                  color: AppTheme.copper.withOpacity(0.25),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                )
              ]
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: isEnabled
              ? () {
                  HapticFeedback.lightImpact();
                  onPressed?.call();
                }
              : null,
          child: Center(
            child: isLoading
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (icon != null) ...[
                        Icon(icon, size: 20, color: textColor),
                        const SizedBox(width: 8),
                      ],
                      Text(
                        text,
                        style: TextStyle(
                          color: textColor,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

