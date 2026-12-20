import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_theme.dart';
import '../controllers/auth_controller.dart';

enum NameReportAction { ignore, changeNow }

/// Popup shown to a reported member on Admin report #1 and #2.
/// On report #3, Admin changes the name directly without prompting Ignore/Change Now.
Future<NameReportAction?> showNameReportPopupDialog(
  BuildContext context, {
  required int reportCount,
  required String reason,
}) {
  final capped = reportCount.clamp(1, 3);
  return showDialog<NameReportAction>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppTheme.warningAmber, width: 1.4),
      ),
      title: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: AppTheme.warningAmber,
            size: 22,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Name Reported ($capped/3)',
              style: const TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 16.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      content: Text(
        'Your family Admin requested that you change your display name.\n\n'
        'Reason: $reason\n\n'
        'Warning: After 3 reports, the Admin will directly change your name for all group members without asking.',
        style: const TextStyle(
          color: AppTheme.textSecondary,
          fontSize: 13,
          height: 1.4,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, NameReportAction.ignore),
          child: const Text(
            'Ignore',
            style: TextStyle(color: AppTheme.textMuted),
          ),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, NameReportAction.changeNow),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.copper,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: const Text('Change Now'),
        ),
      ],
    ),
  );
}

/// Dialog requiring the user to type [requiredPhrase] before confirming deletion.
Future<bool> showTypedConfirmDeleteDialog(
  BuildContext context, {
  required String title,
  required String description,
  required String requiredPhrase,
  required String confirmLabel,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _TypedConfirmDeleteDialog(
      title: title,
      description: description,
      requiredPhrase: requiredPhrase,
      confirmLabel: confirmLabel,
    ),
  );
  return result == true;
}

class _TypedConfirmDeleteDialog extends StatefulWidget {
  final String title;
  final String description;
  final String requiredPhrase;
  final String confirmLabel;

  const _TypedConfirmDeleteDialog({
    required this.title,
    required this.description,
    required this.requiredPhrase,
    required this.confirmLabel,
  });

  @override
  State<_TypedConfirmDeleteDialog> createState() =>
      _TypedConfirmDeleteDialogState();
}

class _TypedConfirmDeleteDialogState extends State<_TypedConfirmDeleteDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _matches = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String val) {
    final nextMatch =
        val.trim().toLowerCase() == widget.requiredPhrase.trim().toLowerCase();
    if (nextMatch != _matches) {
      setState(() => _matches = nextMatch);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppTheme.sosRed, width: 1.3),
      ),
      title: Row(
        children: [
          const Icon(Icons.delete_forever_rounded,
              color: AppTheme.sosRed, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.title,
              style: const TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 16.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.description,
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 13,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.sosRed.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
                border:
                    Border.all(color: AppTheme.sosRed.withValues(alpha: 0.35)),
              ),
              child: SelectableText(
                widget.requiredPhrase,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _controller,
              onChanged: _onChanged,
              style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13.5),
              decoration: InputDecoration(
                hintText: 'Type the exact phrase above...',
                hintStyle: const TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 12.5,
                ),
                filled: true,
                fillColor: AppTheme.surfaceElevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: AppTheme.surfaceBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(
                    color: _matches ? AppTheme.successGreen : AppTheme.sosRed,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 44,
              child: ElevatedButton(
                onPressed: _matches ? () => Navigator.pop(context, true) : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.sosRed,
                  disabledBackgroundColor:
                      AppTheme.sosRed.withValues(alpha: 0.25),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: Text(
                  widget.confirmLabel,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text(
            'Cancel',
            style: TextStyle(color: AppTheme.textMuted),
          ),
        ),
      ],
    );
  }
}

/// Alerts the user when another member in the same family room already uses their name,
/// offering an immediate "Use Another Name" option.
Future<void> showDuplicateNameOptionDialog(
  BuildContext context,
  WidgetRef ref, {
  required String familyId,
  required String conflictingName,
  String? currentNickname,
}) =>
    _showGroupRenameDialog(
      context,
      ref,
      familyId: familyId,
      title: 'Name Already Used in Group',
      description:
          'Another member in this group is already using "$conflictingName". Please choose a different name so members do not confuse you on the map.',
      confirmLabel: 'Use Another Name',
      forbiddenName: conflictingName,
      initialName: currentNickname ?? '',
    );

/// Allows the user to immediately change their group nickname (e.g. from "Change Now"
/// on an Admin report popup) without navigating away from the map.
Future<void> showQuickNicknameChangeDialog(
  BuildContext context,
  WidgetRef ref, {
  required String familyId,
  String? currentNickname,
}) =>
    _showGroupRenameDialog(
      context,
      ref,
      familyId: familyId,
      title: 'Change Group Name',
      description:
          'Enter a new display name visible to your family group on the map.',
      confirmLabel: 'Save New Name',
      initialName: currentNickname ?? '',
    );

Future<void> _showGroupRenameDialog(
  BuildContext context,
  WidgetRef ref, {
  required String familyId,
  required String title,
  required String description,
  required String confirmLabel,
  String? forbiddenName,
  String initialName = '',
}) async {
  final newName = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _DuplicateNameDialog(
      title: title,
      description: description,
      confirmLabel: confirmLabel,
      forbiddenName: forbiddenName,
      initialName: initialName,
    ),
  );
  if (newName == null || newName.trim().isEmpty || !context.mounted) return;

  try {
    final repo = ref.read(authRepositoryProvider);
    final uid = repo.currentUser?.id;
    if (uid != null) {
      final conflict = await repo.findNameConflictInFamily(
        familyId: familyId,
        candidateName: newName.trim(),
        excludeUserId: uid,
      );
      if (conflict != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '"${newName.trim()}" is already used by another member. Choose a different name.',
            ),
            backgroundColor: AppTheme.warningAmber,
          ),
        );
        return;
      }
    }
    await repo.updateMemberNickname(
      familyId: familyId,
      nickname: newName.trim(),
    );
    if (context.mounted) {
      ref.invalidate(familyMembersProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Your group name was changed to "${newName.trim()}".'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not update name: $e'),
          backgroundColor: AppTheme.sosRed,
        ),
      );
    }
  }
}

class _DuplicateNameDialog extends StatefulWidget {
  final String title;
  final String description;
  final String confirmLabel;
  final String? forbiddenName;
  final String initialName;

  const _DuplicateNameDialog({
    required this.title,
    required this.description,
    required this.confirmLabel,
    this.forbiddenName,
    required this.initialName,
  });

  @override
  State<_DuplicateNameDialog> createState() => _DuplicateNameDialogState();
}

class _DuplicateNameDialogState extends State<_DuplicateNameDialog> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppTheme.warningAmber),
      ),
        title: Row(
        children: [
          const Icon(Icons.group_outlined, color: AppTheme.warningAmber, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.title,
              style: const TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.description,
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 13,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              maxLength: 40,
              style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
              decoration: InputDecoration(
                counterText: '',
                labelText: 'New Group Name',
                hintText: 'Enter a unique name...',
                filled: true,
                fillColor: AppTheme.surfaceElevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: AppTheme.surfaceBorder),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(
                _error!,
                style: const TextStyle(color: AppTheme.sosRed, fontSize: 11.5),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text(
            'Later',
            style: TextStyle(color: AppTheme.textMuted),
          ),
        ),
        ElevatedButton(
          onPressed: () {
            final clean = _controller.text.trim();
            if (clean.length < 2) {
              setState(() => _error = 'Enter at least 2 characters.');
              return;
            }
            if (widget.forbiddenName != null &&
                clean.toLowerCase() ==
                    widget.forbiddenName!.trim().toLowerCase()) {
              setState(
                () => _error =
                    'Please pick a name different from "${widget.forbiddenName}".',
              );
              return;
            }
            Navigator.pop(context, clean);
          },
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.copper,
            foregroundColor: Colors.white,
          ),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
