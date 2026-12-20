import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/member_avatar_widget.dart';
import '../../domain/models/member_map_state.dart';

/// Generates crisp high-DPI PNG bitmaps for Mappls GL [Symbol] annotations.
class MapplsMarkerBitmapBuilder {
  MapplsMarkerBitmapBuilder._();

  static final Map<String, Uint8List> _memberCache = <String, Uint8List>{};
  static final Map<String, Uint8List> _placeCache = <String, Uint8List>{};

  static void clearCache() {
    _memberCache.clear();
    _placeCache.clear();
  }

  static String memberImageKey(
    MemberMapState member, {
    required Color ringColor,
    required bool isSelected,
    required bool isSos,
  }) {
    return [
      'm',
      member.userId,
      member.displayName,
      member.isSelf ? '1' : '0',
      member.batteryLevel,
      member.isCharging ? '1' : '0',
      member.sharingPaused ? '1' : '0',
      member.motionMode,
      ringColor.toARGB32(),
      isSelected ? '1' : '0',
      isSos ? '1' : '0',
      member.avatarUrl?.hashCode ?? 0,
    ].join('_');
  }

  static Future<Uint8List> buildMemberPinBitmap(
    MemberMapState member, {
    required Color ringColor,
    required bool isSelected,
    required bool isSos,
  }) async {
    final key = memberImageKey(
      member,
      ringColor: ringColor,
      isSelected: isSelected,
      isSos: isSos,
    );
    final cached = _memberCache[key];
    if (cached != null) return cached;

    const double scale = 2.5;
    const double logicalW = 120;
    const double logicalH = 116;
    const double w = logicalW * scale;
    const double h = logicalH * scale;
    const double cx = w / 2;
    const double circleY = 36 * scale;
    final double radius = (isSelected ? 30 : 27) * scale;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, w, h));

    // Selection or SOS glow halo
    if (isSos || isSelected) {
      final haloPaint = Paint()
        ..color = (isSos ? AppTheme.sosRed : ringColor).withValues(alpha: 0.34)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
      canvas.drawCircle(Offset(cx, circleY), radius + 7 * scale, haloPaint);
    }

    // Drop shadow
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.55)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    canvas.drawCircle(Offset(cx, circleY + 2 * scale), radius + 2, shadowPaint);

    // Inner fill circle
    final bgColor = _presetBgColor(member.avatarUrl) ?? const Color(0xFF1F1D1B);
    canvas.drawCircle(
      Offset(cx, circleY),
      radius,
      Paint()..color = bgColor,
    );

    // Avatar photo or initial / preset label inside circle
    ui.Image? decodedAvatar;
    final rawAvatar = member.avatarUrl?.trim();
    if (rawAvatar != null && rawAvatar.startsWith('data:image/')) {
      final commaIdx = rawAvatar.indexOf(',');
      if (commaIdx != -1) {
        try {
          final bytes = base64Decode(rawAvatar.substring(commaIdx + 1));
          final codec = await ui.instantiateImageCodec(bytes);
          final frame = await codec.getNextFrame();
          decodedAvatar = frame.image;
        } catch (_) {}
      }
    }

    if (decodedAvatar != null) {
      canvas.save();
      canvas.clipPath(
        Path()..addOval(Rect.fromCircle(center: Offset(cx, circleY), radius: radius - 2)),
      );
      final srcRect = Rect.fromLTWH(
        0,
        0,
        decodedAvatar.width.toDouble(),
        decodedAvatar.height.toDouble(),
      );
      final dstRect = Rect.fromCircle(center: Offset(cx, circleY), radius: radius);
      canvas.drawImageRect(decodedAvatar, srcRect, dstRect, Paint()..filterQuality = FilterQuality.high);
      canvas.restore();
      decodedAvatar.dispose();
    } else {
      final initial = member.displayName.trim().isNotEmpty
          ? member.displayName.trim()[0].toUpperCase()
          : 'M';
      _drawCenteredText(
        canvas,
        initial,
        center: Offset(cx, circleY),
        fontSize: (isSelected ? 22 : 20) * scale,
        color: Colors.white,
        fontWeight: FontWeight.w800,
      );
    }

    // Colored ring border
    canvas.drawCircle(
      Offset(cx, circleY),
      radius,
      Paint()
        ..color = ringColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = (isSelected ? 3.8 : 3.2) * scale,
    );

    // Pointer triangle at bottom of circle
    final triTop = circleY + radius - 2;
    final triPath = Path()
      ..moveTo(cx - 5.5 * scale, triTop)
      ..lineTo(cx + 5.5 * scale, triTop)
      ..lineTo(cx, triTop + 6.5 * scale)
      ..close();
    canvas.drawPath(triPath, Paint()..color = ringColor);

    // Battery pill badge (top-right)
    final Color battColor;
    if (member.isCharging) {
      battColor = AppTheme.successGreen;
    } else if (member.batteryLevel <= 15) {
      battColor = AppTheme.sosRed;
    } else if (member.batteryLevel <= 30) {
      battColor = AppTheme.warningAmber;
    } else {
      battColor = const Color(0xFF141312);
    }
    final battText = member.isCharging
        ? '⚡${member.batteryLevel}%'
        : '${member.batteryLevel}%';
    _drawPill(
      canvas,
      text: battText,
      center: Offset(cx + radius - 2 * scale, circleY - radius + 3 * scale),
      bgColor: battColor,
      borderColor: ringColor.withValues(alpha: 0.7),
      textColor: Colors.white,
      fontSize: 8.5 * scale,
      padX: 5 * scale,
      padY: 2 * scale,
      scale: scale,
    );

    // Motion / paused badge (bottom-right)
    final badgeText = member.sharingPaused ? '⏸' : member.motionIcon;
    final badgeBg = member.sharingPaused
        ? AppTheme.warningAmber
        : const Color(0xFF2B2825);
    final badgeCenter =
        Offset(cx + radius - 3 * scale, circleY + radius - 5 * scale);
    canvas.drawCircle(badgeCenter, 9.5 * scale, Paint()..color = badgeBg);
    canvas.drawCircle(
      badgeCenter,
      9.5 * scale,
      Paint()
        ..color = ringColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4 * scale,
    );
    _drawCenteredText(
      canvas,
      badgeText,
      center: badgeCenter,
      fontSize: 10 * scale,
      color: Colors.white,
      fontWeight: FontWeight.w700,
    );

    // Bottom member name pill
    final label = member.isSelf
        ? '${member.displayName} (You)'
        : member.displayName;
    final truncated = label.length > 14 ? '${label.substring(0, 13)}…' : label;
    _drawPill(
      canvas,
      text: truncated,
      center: Offset(cx, triTop + 17 * scale),
      bgColor: isSos
          ? AppTheme.sosRed
          : const Color(0xFF141312).withValues(alpha: 0.94),
      borderColor: isSos
          ? Colors.white
          : (isSelected
              ? ringColor
              : ringColor.withValues(alpha: 0.6)),
      textColor: Colors.white,
      fontSize: 10.5 * scale,
      padX: 8 * scale,
      padY: 3 * scale,
      scale: scale,
    );

    final picture = recorder.endRecording();
    final image = await picture.toImage(w.toInt(), h.toInt());
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final bytes = byteData!.buffer.asUint8List();
    if (_memberCache.length > 48) _memberCache.clear();
    _memberCache[key] = bytes;
    return bytes;
  }

  static Future<Uint8List> buildPlacePinBitmap(String title) async {
    final clean = title.length > 18 ? '${title.substring(0, 17)}…' : title;
    final cached = _placeCache[clean];
    if (cached != null) return cached;

    const double scale = 2.5;
    const double w = 130 * scale;
    const double h = 64 * scale;
    const double cx = w / 2;
    const double cy = 36 * scale;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, w, h));

    _drawPill(
      canvas,
      text: clean,
      center: Offset(cx, 14 * scale),
      bgColor: const Color(0xFF141312).withValues(alpha: 0.95),
      borderColor: AppTheme.copperLight,
      textColor: Colors.white,
      fontSize: 10 * scale,
      padX: 7 * scale,
      padY: 2.8 * scale,
      scale: scale,
    );

    canvas.drawCircle(
      Offset(cx, cy),
      11 * scale,
      Paint()..color = AppTheme.copper,
    );
    canvas.drawCircle(
      Offset(cx, cy),
      11 * scale,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2 * scale,
    );
    canvas.drawCircle(
      Offset(cx, cy),
      4 * scale,
      Paint()..color = Colors.white,
    );

    final path = Path()
      ..moveTo(cx - 5 * scale, cy + 8 * scale)
      ..lineTo(cx + 5 * scale, cy + 8 * scale)
      ..lineTo(cx, cy + 18 * scale)
      ..close();
    canvas.drawPath(path, Paint()..color = AppTheme.copper);

    final picture = recorder.endRecording();
    final image = await picture.toImage(w.toInt(), h.toInt());
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final bytes = byteData!.buffer.asUint8List();
    if (_placeCache.length > 24) _placeCache.clear();
    _placeCache[clean] = bytes;
    return bytes;
  }

  static Color? _presetBgColor(String? avatarUrl) {
    final parsed = MemberAvatarWidget.parsePreset(avatarUrl);
    return parsed?.color;
  }

  static void _drawCenteredText(
    Canvas canvas,
    String text, {
    required Offset center,
    required double fontSize,
    required Color color,
    required FontWeight fontWeight,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: fontWeight,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    painter.paint(
      canvas,
      Offset(center.dx - painter.width / 2, center.dy - painter.height / 2),
    );
  }

  static void _drawPill(
    Canvas canvas, {
    required String text,
    required Offset center,
    required Color bgColor,
    required Color borderColor,
    required Color textColor,
    required double fontSize,
    required double padX,
    required double padY,
    required double scale,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: textColor,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    final rectW = painter.width + padX * 2;
    final rectH = painter.height + padY * 2;
    final rect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: center, width: rectW, height: rectH),
      Radius.circular(10 * scale),
    );
    canvas.drawRRect(rect, Paint()..color = bgColor);
    canvas.drawRRect(
      rect,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2 * scale,
    );
    painter.paint(
      canvas,
      Offset(center.dx - painter.width / 2, center.dy - painter.height / 2),
    );
  }
}
