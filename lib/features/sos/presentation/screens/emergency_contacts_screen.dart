import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../../../core/services/supabase_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_text_field.dart';
import '../../../../core/widgets/glass_container.dart';
import '../../domain/models/emergency_contact_model.dart';
import '../../services/sos_service.dart';

final emergencyContactsProvider =
    FutureProvider.autoDispose<List<EmergencyContactModel>>((ref) async {
  final uid = SupabaseService.currentUserId;
  if (uid == null) return [];
  final service = SosService();
  return service.getEmergencyContacts(uid);
});

class EmergencyContactsScreen extends ConsumerStatefulWidget {
  const EmergencyContactsScreen({super.key});

  @override
  ConsumerState<EmergencyContactsScreen> createState() =>
      _EmergencyContactsScreenState();
}

class _EmergencyContactsScreenState
    extends ConsumerState<EmergencyContactsScreen> {
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  bool _isSaving = false;

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _showAddContactDialog() async {
    _nameController.clear();
    _phoneController.clear();

    // Check contacts permission
    final permission = await Permission.contacts.status;
    if (!permission.isGranted) {
      await Permission.contacts.request();
    }

    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          return AlertDialog(
            backgroundColor: AppTheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: const BorderSide(color: AppTheme.surfaceBorder),
            ),
            title: const Text(
              'Add SOS Contact (Max 4)',
              style: TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppTextField(
                  controller: _nameController,
                  label: 'Contact Name',
                  hint: 'e.g. Mom, Uncle Joe, Dr. Smith',
                  prefixIcon: Icons.person_outline,
                ),
                const SizedBox(height: 14),
                AppTextField(
                  controller: _phoneController,
                  label: 'Phone Number',
                  hint: '+1 234 567 8900',
                  prefixIcon: Icons.phone_outlined,
                  keyboardType: TextInputType.phone,
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel', style: TextStyle(color: AppTheme.textMuted)),
              ),
              AppButton(
                text: 'Save Contact',
                width: 130,
                height: 42,
                isLoading: _isSaving,
                onPressed: () async {
                  final name = _nameController.text.trim();
                  final phone = _phoneController.text.trim();
                  if (name.isEmpty || phone.isEmpty) return;

                  setDialogState(() => _isSaving = true);
                  try {
                    await SosService().addEmergencyContact(name: name, phoneNumber: phone);
                    if (ctx.mounted) {
                      Navigator.of(ctx).pop();
                    }
                    if (!mounted) return;
                    ref.invalidate(emergencyContactsProvider);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Emergency contact added successfully!'),
                        backgroundColor: AppTheme.successGreen,
                      ),
                    );
                  } catch (e) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(e.toString()), backgroundColor: AppTheme.sosRed),
                    );
                  } finally {
                    setDialogState(() => _isSaving = false);
                  }
                },
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final contactsAsync = ref.watch(emergencyContactsProvider);

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: const Text('SOS Emergency Contacts'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header description card
              GlassContainer(
                padding: const EdgeInsets.all(18),
                backgroundColor: AppTheme.surfaceElevated.withOpacity(0.5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.sosRed.withOpacity(0.15),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.phone_in_talk_rounded, color: AppTheme.sosRed, size: 24),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'One-Tap SOS Quick Dial',
                            style: TextStyle(
                              color: AppTheme.textPrimary,
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Add up to 4 trusted phone contacts. During an emergency, you or your family members can tap to immediately open your phone dialer and call them.',
                            style: TextStyle(color: AppTheme.textSecondary, fontSize: 12, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Contacts Counter & Add Button Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  contactsAsync.maybeWhen(
                    data: (contacts) => Text(
                      '${contacts.length} of 4 Contacts Added',
                      style: const TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    orElse: () => const Text(
                      'Emergency Contacts',
                      style: TextStyle(color: AppTheme.textPrimary, fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                  ),
                  contactsAsync.maybeWhen(
                    data: (contacts) => contacts.length < 4
                        ? TextButton.icon(
                            onPressed: _showAddContactDialog,
                            icon: const Icon(Icons.add_rounded, size: 16, color: AppTheme.copperLight),
                            label: const Text(
                              'Add Contact',
                              style: TextStyle(color: AppTheme.copperLight, fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                          )
                        : const Text(
                            '(Max 4 Reached)',
                            style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                          ),
                    orElse: () => const SizedBox.shrink(),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Contact List
              contactsAsync.when(
                loading: () => const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24.0),
                    child: CircularProgressIndicator(color: AppTheme.copper),
                  ),
                ),
                error: (err, _) => GlassContainer(
                  child: Text('Error loading contacts: $err', style: const TextStyle(color: AppTheme.sosRed)),
                ),
                data: (contacts) {
                  if (contacts.isEmpty) {
                    return GlassContainer(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        children: [
                          const Icon(Icons.contact_phone_outlined, size: 40, color: AppTheme.textMuted),
                          const SizedBox(height: 12),
                          const Text(
                            'No Emergency Contacts Yet',
                            style: TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold, fontSize: 15),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Add up to 4 trusted family or emergency numbers.',
                            style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                          ),
                          const SizedBox(height: 16),
                          AppButton(
                            text: 'Add First Contact',
                            icon: Icons.person_add_rounded,
                            onPressed: _showAddContactDialog,
                          ),
                        ],
                      ),
                    );
                  }

                  return Column(
                    children: contacts.map((contact) {
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppTheme.surfaceBorder),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              backgroundColor: AppTheme.sosRed.withOpacity(0.15),
                              child: Text(
                                contact.name.isNotEmpty ? contact.name[0].toUpperCase() : 'C',
                                style: const TextStyle(color: AppTheme.sosRed, fontWeight: FontWeight.bold),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    contact.name,
                                    style: const TextStyle(
                                      color: AppTheme.textPrimary,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    contact.phoneNumber,
                                    style: const TextStyle(
                                      color: AppTheme.textSecondary,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // Quick Call Button
                            IconButton(
                              icon: const Icon(Icons.phone_rounded, color: AppTheme.successGreen),
                              tooltip: 'Call Now',
                              onPressed: () => SosService.makePhoneCall(contact.phoneNumber),
                            ),
                            // Delete Button
                            IconButton(
                              icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.textMuted),
                              tooltip: 'Delete',
                              onPressed: () async {
                                await SosService().deleteEmergencyContact(contact.id);
                                ref.invalidate(emergencyContactsProvider);
                              },
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

