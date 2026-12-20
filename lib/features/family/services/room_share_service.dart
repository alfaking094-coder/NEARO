import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/theme/app_theme.dart';

class RoomShareService {
  RoomShareService._();

  static String generateShareLink(String inviteCode) {
    return 'https://familylocator.app/join?code=${inviteCode.toUpperCase()}';
  }

  static String generateShareMessage({required String roomName, required String inviteCode}) {
    final link = generateShareLink(inviteCode);
    return 'Join our private family room "$roomName" on Nearo!\n\n'
        'Room Code: $inviteCode\n'
        'Or tap this link to join directly: $link';
  }

  /// Share directly to WhatsApp
  static Future<bool> shareToWhatsApp({required String roomName, required String inviteCode}) async {
    final message = generateShareMessage(roomName: roomName, inviteCode: inviteCode);
    final nativeUri = Uri.parse('whatsapp://send?text=${Uri.encodeComponent(message)}');
    final webUri = Uri.parse('https://api.whatsapp.com/send?text=${Uri.encodeComponent(message)}');

    if (await canLaunchUrl(nativeUri)) {
      return launchUrl(nativeUri);
    } else {
      return launchUrl(webUri, mode: LaunchMode.externalApplication);
    }
  }

  /// Share directly via Android SMS
  static Future<bool> shareToSms({required String roomName, required String inviteCode}) async {
    final message = generateShareMessage(roomName: roomName, inviteCode: inviteCode);
    final smsUri = Uri.parse('sms:?body=${Uri.encodeComponent(message)}');

    if (await canLaunchUrl(smsUri)) {
      return launchUrl(smsUri);
    }
    return false;
  }

  /// Share to Instagram (Copies link & opens Instagram Direct/Story)
  static Future<void> shareToInstagram({
    required BuildContext context,
    required String roomName,
    required String inviteCode,
  }) async {
    final message = generateShareMessage(roomName: roomName, inviteCode: inviteCode);
    await Clipboard.setData(ClipboardData(text: message));

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Room invite copied! Opening Instagram to paste in DM or Story...'),
          backgroundColor: Color(0xFFC13584),
        ),
      );
    }

    final nativeUri = Uri.parse('instagram://');
    final webUri = Uri.parse('https://www.instagram.com/direct/inbox/');

    if (await canLaunchUrl(nativeUri)) {
      await launchUrl(nativeUri);
    } else {
      await launchUrl(webUri, mode: LaunchMode.externalApplication);
    }
  }

  /// Show dedicated share modal with WhatsApp, Instagram, and SMS only
  static void showShareOptionsModal({
    required BuildContext context,
    required String roomName,
    required String inviteCode,
  }) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 16.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Handle pill
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppTheme.textMuted.withOpacity(0.5),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppTheme.copper.withOpacity(0.15),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.share_rounded, color: AppTheme.copperLight, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Share Room Invite',
                          style: TextStyle(
                            color: AppTheme.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        Text(
                          'Code: $inviteCode (Link or Code to Join)',
                          style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 20),

                // 1. WhatsApp Button
                _ShareChannelTile(
                  icon: Icons.chat_rounded,
                  iconColor: Colors.white,
                  backgroundColor: const Color(0xFF25D366),
                  title: 'WhatsApp',
                  subtitle: 'Send instant room invite link to family chat',
                  onTap: () {
                    Navigator.pop(ctx);
                    shareToWhatsApp(roomName: roomName, inviteCode: inviteCode);
                  },
                ),
                const SizedBox(height: 10),

                // 2. Instagram Button
                _ShareChannelTile(
                  icon: Icons.camera_alt_rounded,
                  iconColor: Colors.white,
                  backgroundColor: const Color(0xFFE1306C),
                  title: 'Instagram',
                  subtitle: 'Copy invite link & open Instagram Direct / Story',
                  onTap: () {
                    Navigator.pop(ctx);
                    shareToInstagram(context: context, roomName: roomName, inviteCode: inviteCode);
                  },
                ),
                const SizedBox(height: 10),

                // 3. SMS Button
                _ShareChannelTile(
                  icon: Icons.textsms_rounded,
                  iconColor: Colors.white,
                  backgroundColor: const Color(0xFF0284C7),
                  title: 'SMS Message',
                  subtitle: 'Direct text message to phone number',
                  onTap: () {
                    Navigator.pop(ctx);
                    shareToSms(roomName: roomName, inviteCode: inviteCode);
                  },
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ShareChannelTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color backgroundColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ShareChannelTile({
    required this.icon,
    required this.iconColor,
    required this.backgroundColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.surfaceElevated,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: backgroundColor,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: iconColor, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: AppTheme.textPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: AppTheme.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios_rounded, color: AppTheme.textMuted, size: 14),
            ],
          ),
        ),
      ),
    );
  }
}

