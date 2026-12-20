import 'package:flutter/material.dart';
import '../services/app_update_service.dart';
import '../theme/app_theme.dart';

/// Shows an in-app patch update prompt that downloads and opens the Android installer.
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppReleaseInfo release,
) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: !release.isMandatory,
    builder: (ctx) => _AppUpdateDialogBody(release: release),
  );
}

class _AppUpdateDialogBody extends StatefulWidget {
  final AppReleaseInfo release;
  const _AppUpdateDialogBody({required this.release});

  @override
  State<_AppUpdateDialogBody> createState() => _AppUpdateDialogBodyState();
}

class _AppUpdateDialogBodyState extends State<_AppUpdateDialogBody> {
  bool _isDownloading = false;
  double _progress = 0.0;
  int _received = 0;
  int _total = 0;
  String? _downloadedPath;
  String? _error;

  String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  Future<void> _startDownloadAndInstall() async {
    if (_downloadedPath != null) {
      try {
        await AppUpdateService.instance.installApk(_downloadedPath!);
        if (mounted) setState(() => _error = null);
      } catch (e) {
        if (mounted) {
          setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
        }
      }
      return;
    }

    setState(() {
      _isDownloading = true;
      _error = null;
      _progress = 0.0;
      _received = 0;
      _total = 0;
    });

    try {
      final path = await AppUpdateService.instance.downloadApk(
        widget.release,
        onProgress: (pct, recv, tot) {
          if (!mounted) return;
          setState(() {
            _progress = pct;
            _received = recv;
            _total = tot;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _downloadedPath = path;
      });
      await AppUpdateService.instance.installApk(path);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    return PopScope(
      canPop: !release.isMandatory && !_isDownloading,
      child: AlertDialog(
        backgroundColor: AppTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: AppTheme.copper.withValues(alpha: 0.45)),
        ),
        title: Row(
          children: [
            const Icon(Icons.system_update_rounded, color: AppTheme.copperLight),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Update Available • v${release.version}',
                style: const TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 16.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              release.releaseNotes.isNotEmpty
                  ? release.releaseNotes
                  : 'A newer patch of Nearo is ready to download and install automatically.',
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 13,
                height: 1.4,
              ),
            ),
            if (_isDownloading) ...[
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: _total > 0 ? _progress : null,
                  minHeight: 8,
                  color: AppTheme.copper,
                  backgroundColor: AppTheme.surfaceElevated,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _total > 0
                    ? 'Downloading ${_mb(_received)} / ${_mb(_total)} MB (${(_progress * 100).round()}%)'
                    : 'Downloading ${_mb(_received)} MB...',
                style: const TextStyle(
                  color: AppTheme.copperLight,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (_downloadedPath != null && !_isDownloading) ...[
              const SizedBox(height: 12),
              const Text(
                'Download complete! Tap Install Now if the Android installer prompt did not open.',
                style: TextStyle(
                  color: AppTheme.successGreen,
                  fontSize: 12,
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.sosRed.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppTheme.sosRed.withValues(alpha: 0.45),
                  ),
                ),
                child: Text(
                  _error!,
                  style: const TextStyle(color: AppTheme.sosRed, fontSize: 12),
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (!release.isMandatory && !_isDownloading)
            TextButton(
              onPressed: () => Navigator.pop(ctxPop(context)),
              child: const Text(
                'Later',
                style: TextStyle(color: AppTheme.textMuted),
              ),
            ),
          ElevatedButton.icon(
            onPressed: _isDownloading ? null : _startDownloadAndInstall,
            icon: Icon(
              _downloadedPath != null
                  ? Icons.install_mobile_rounded
                  : Icons.download_rounded,
              size: 18,
            ),
            label: Text(
              _downloadedPath != null
                  ? 'Install Now'
                  : (_isDownloading ? 'Downloading...' : 'Update & Download'),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.copper,
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  BuildContext ctxPop(BuildContext context) => context;
}
