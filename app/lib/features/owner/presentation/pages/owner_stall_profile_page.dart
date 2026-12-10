import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:kantin_cerdas/features/owner/application/owner_state.dart';
import 'package:kantin_cerdas/features/owner/presentation/widgets/owner_optional_photo_field.dart';
import 'package:kantin_cerdas/features/owner/presentation/widgets/owner_presentation_helpers.dart';
import 'package:kantin_cerdas/shared/utils/kc_status_tone.dart';
import 'package:kantin_cerdas/shared/widgets/kc_confirm_sheet.dart';
import 'package:kantin_cerdas/shared/widgets/kc_form_field.dart';
import 'package:kantin_cerdas/shared/widgets/kc_primary_button.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// UI-OWNER-002 — Pembuatan & Pengelolaan Profil Kantin.
///
/// 3 field wajib: Nama Kantin, Kampus/Universitas (`OWNER-001`), Lokasi fisik detail;
/// deskripsi & foto opsional; jadwal mingguan informatif (collapsible); estimasi
/// persiapan umum; penerbitan kantin tanpa Unpublish (`OWNER-002B`) dengan status awal Tutup.
class OwnerStallProfilePage extends StatefulWidget {
  const OwnerStallProfilePage({
    super.key,
    required this.stall,
    required this.schedules,
    required this.publishEligibility,
    required this.onSaveStall,
    required this.onPublishStall,
    required this.onToggleOpen,
    this.onSaveSchedules,
    this.onPickPhoto,
    this.onOpenMenus,
    this.isSaving = false,
    this.errorMessage,
    this.photoProvider,
    this.hasPendingPhoto = false,
    this.isPickingPhoto = false,
    this.onDiscardPhoto,
    this.photoError,
  });

  final OwnerStallDto? stall;
  final List<StallScheduleDto> schedules;
  final OwnerPublishEligibilityDto publishEligibility;
  final Future<bool> Function({
    required String name,
    required String campus,
    required String block,
    required String description,
    required int waitMinutes,
    required bool isNew,
  })
  onSaveStall;
  final VoidCallback onPublishStall;
  final ValueChanged<bool> onToggleOpen;
  final ValueChanged<List<StallScheduleDto>>? onSaveSchedules;
  final VoidCallback? onPickPhoto;
  final VoidCallback? onOpenMenus;
  final bool isSaving;
  final String? errorMessage;
  final ImageProvider<Object>? photoProvider;
  final bool hasPendingPhoto;
  final bool isPickingPhoto;
  final VoidCallback? onDiscardPhoto;
  final String? photoError;

  @override
  State<OwnerStallProfilePage> createState() => _OwnerStallProfilePageState();
}

class _OwnerStallProfilePageState extends State<OwnerStallProfilePage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _campusController;
  late final TextEditingController _blockController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _waitMinutesController;
  late List<StallScheduleDto> _editableSchedules;
  bool _isConfirmingPublish = false;
  bool _saveInFlight = false;

  bool get _isNew => widget.stall == null;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.stall?.name ?? '');
    _campusController = TextEditingController(text: widget.stall?.campus ?? '');
    _blockController = TextEditingController(text: widget.stall?.block ?? '');
    _descriptionController = TextEditingController(
      text: widget.stall?.description ?? '',
    );
    _waitMinutesController = TextEditingController(
      text: '${widget.stall?.waitMinutes ?? 10}',
    );
    _editableSchedules = _normalizeSchedules(widget.schedules);
  }

  @override
  void didUpdateWidget(covariant OwnerStallProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Hidrasi form ketika profil kantin baru selesai dimuat di dalam IndexedStack
    // tanpa menimpa ketikan user ketika terjadi error simpan jaringan.
    if (oldWidget.stall?.id != widget.stall?.id && widget.stall != null) {
      final stall = widget.stall!;
      _nameController.text = stall.name;
      _campusController.text = stall.campus;
      _blockController.text = stall.block;
      _descriptionController.text = stall.description;
      _waitMinutesController.text = '${stall.waitMinutes}';
      _editableSchedules = _normalizeSchedules(widget.schedules);
    } else if (oldWidget.schedules.isEmpty && widget.schedules.isNotEmpty) {
      _editableSchedules = _normalizeSchedules(widget.schedules);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _campusController.dispose();
    _blockController.dispose();
    _descriptionController.dispose();
    _waitMinutesController.dispose();
    super.dispose();
  }

  List<StallScheduleDto> _normalizeSchedules(List<StallScheduleDto> existing) {
    final byDay = {for (final s in existing) s.dayOfWeek: s};
    return [
      for (var day = 1; day <= 7; day++)
        byDay[day] ??
            StallScheduleDto(
              dayOfWeek: day,
              isOpenDay: day <= 5,
              openTime: day <= 5 ? '08:00' : null,
              closeTime: day <= 5 ? '16:00' : null,
            ),
    ];
  }

  Future<void> _handleSave() async {
    if (_saveInFlight || widget.isSaving || widget.isPickingPhoto) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    _saveInFlight = true;
    try {
      if (widget.hasPendingPhoto) {
        final confirmed = await OwnerOptionalPhotoField.confirmSave(
          context,
          subject: 'kantin',
          replacesExisting: widget.stall?.hasPhoto == true,
        );
        if (!confirmed || !mounted || widget.isSaving) return;
      }
      final wait = int.tryParse(_waitMinutesController.text.trim()) ?? 0;
      await widget.onSaveStall(
        name: _nameController.text.trim(),
        campus: _campusController.text.trim(),
        block: _blockController.text.trim(),
        description: _descriptionController.text.trim(),
        waitMinutes: wait,
        isNew: _isNew,
      );
    } finally {
      _saveInFlight = false;
    }
  }

  Future<void> _confirmPublish() async {
    if (widget.isSaving || _isConfirmingPublish) return;
    _isConfirmingPublish = true;
    try {
      final confirmed = await KcConfirmSheet.show(
        context,
        title: 'Terbitkan kantin sekarang?',
        description:
            'Kantin yang sudah diterbitkan tidak dapat dibatalkan publikasinya (tanpa Unpublish). '
            'Status awal setelah diterbitkan adalah Tutup hingga kamu membukanya secara manual.',
        confirmLabel: 'Terbitkan Kantin',
        cancelLabel: 'Batal',
      );
      if (confirmed == true && mounted && !widget.isSaving) {
        widget.onPublishStall();
      }
    } finally {
      _isConfirmingPublish = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final stall = widget.stall;
    final eligibility = widget.publishEligibility;

    return Scaffold(
      backgroundColor: colors.surface,
      appBar: AppBar(title: Text(_isNew ? 'Buat Kantin' : 'Informasi Kantin')),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            KcSpacing.pageHorizontal,
            KcSpacing.xs,
            KcSpacing.pageHorizontal,
            KcSpacing.lg,
          ),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OwnerOptionalPhotoField(
                  subject: 'kantin',
                  fallbackIcon: Icons.storefront_outlined,
                  photo: widget.photoProvider,
                  onPick: widget.onPickPhoto,
                  onDiscard: widget.onDiscardPhoto,
                  hasPendingPhoto: widget.hasPendingPhoto,
                  isPicking: widget.isPickingPhoto,
                  isSaving: widget.isSaving,
                  errorMessage: widget.photoError,
                ),
                const SizedBox(height: KcSpacing.md),

                const OwnerSectionHeader(title: 'Informasi Dasar'),
                const SizedBox(height: KcSpacing.sm),

                // 3 Field Wajib (OWNER-001)
                KcFormField(
                  label: 'Nama Kantin *',
                  controller: _nameController,
                  hintText: 'Contoh: Kantin Bu Sari',
                  maxLength: 120,
                  enabled: !widget.isSaving,
                  validator: (v) => (v ?? '').trim().isEmpty
                      ? 'Nama Kantin wajib diisi.'
                      : null,
                ),
                const SizedBox(height: KcSpacing.sm),
                KcFormField(
                  label: 'Kampus/Universitas *',
                  controller: _campusController,
                  hintText: 'Contoh: Universitas Contoh',
                  maxLength: 120,
                  enabled: !widget.isSaving,
                  validator: (v) => (v ?? '').trim().isEmpty
                      ? 'Kampus/Universitas wajib diisi.'
                      : null,
                ),
                const SizedBox(height: KcSpacing.sm),
                KcFormField(
                  label: 'Lokasi fisik detail *',
                  controller: _blockController,
                  hintText: 'Contoh: Kantin Barat Blok A No. 3',
                  maxLength: 60,
                  enabled: !widget.isSaving,
                  validator: (v) => (v ?? '').trim().isEmpty
                      ? 'Lokasi fisik detail wajib diisi.'
                      : null,
                ),
                const SizedBox(height: KcSpacing.sm),
                KcFormField(
                  label: 'Deskripsi (opsional)',
                  controller: _descriptionController,
                  hintText: 'Ceritakan singkat menu andalan kantinmu',
                  maxLines: 3,
                  minLines: 2,
                  maxLength: 2000,
                  enabled: !widget.isSaving,
                ),
                const SizedBox(height: KcSpacing.sm),

                // UI-005 (Approved Option A): helper multi-baris lokal di bawah
                // KcFormField agar tidak terpotong 1 baris oleh InputDecorator.
                KcFormField(
                  label: 'Estimasi Persiapan Umum (menit)',
                  controller: _waitMinutesController,
                  hintText: 'Contoh: 10',
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  enabled: !widget.isSaving,
                  validator: (v) {
                    final parsed = int.tryParse((v ?? '').trim());
                    if (parsed == null || parsed < 0 || parsed > 240) {
                      return 'Masukkan angka 0 sampai 240 menit.';
                    }
                    return null;
                  },
                ),
                const OwnerScopedHelperText(
                  text:
                      'Bersifat informatif untuk pesanan baru, bukan timer otomatis.',
                ),
                const SizedBox(height: KcSpacing.md),

                // Jadwal mingguan informatif datar (collapsible, tanpa kartu luar)
                const OwnerHairlineDivider(),
                Theme(
                  data: theme.copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    shape: const Border(),
                    collapsedShape: const Border(),
                    tilePadding: const EdgeInsets.symmetric(vertical: 4),
                    childrenPadding: const EdgeInsets.only(
                      bottom: KcSpacing.sm,
                    ),
                    title: Text(
                      'Jam Operasional (Informatif)',
                      style: textTheme.titleSmall?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      'Informatif, tidak mengubah status Buka/Tutup otomatis.',
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    children: [
                      const OwnerHairlineDivider(),
                      for (var i = 0; i < _editableSchedules.length; i++) ...[
                        if (i > 0) const OwnerHairlineDivider(),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            _editableSchedules[i].dayLabel,
                            style: textTheme.bodyMedium?.copyWith(
                              color: colors.onSurface,
                            ),
                          ),
                          subtitle: Text(
                            _editableSchedules[i].isOpenDay
                                ? '${_editableSchedules[i].openTime ?? '08:00'} - ${_editableSchedules[i].closeTime ?? '16:00'}'
                                : 'Tutup',
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          value: _editableSchedules[i].isOpenDay,
                          onChanged: widget.isSaving
                              ? null
                              : (open) {
                                  setState(() {
                                    _editableSchedules[i] = StallScheduleDto(
                                      dayOfWeek:
                                          _editableSchedules[i].dayOfWeek,
                                      isOpenDay: open,
                                      openTime: open ? '08:00' : null,
                                      closeTime: open ? '16:00' : null,
                                    );
                                  });
                                },
                        ),
                      ],
                      if (widget.onSaveSchedules != null && !_isNew) ...[
                        const SizedBox(height: KcSpacing.sm),
                        SizedBox(
                          width: double.infinity,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              minHeight: KcSizes.minimumTouchTarget,
                            ),
                            child: OutlinedButton(
                              onPressed: widget.isSaving
                                  ? null
                                  : () => widget.onSaveSchedules!(
                                      _editableSchedules,
                                    ),
                              child: const Text('Simpan Jadwal'),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const OwnerHairlineDivider(),

                if (widget.errorMessage != null &&
                    widget.errorMessage!.trim().isNotEmpty) ...[
                  const SizedBox(height: KcSpacing.md),
                  OwnerInlineErrorBanner(message: widget.errorMessage!),
                ],
                const SizedBox(height: KcSpacing.md),

                KcPrimaryButton(
                  label: _isNew ? 'Simpan & Buat Kantin' : 'Simpan Perubahan',
                  loadingLabel: 'Menyimpan...',
                  isLoading: widget.isSaving,
                  onPressed: widget.isPickingPhoto ? null : _handleSave,
                ),

                // Status publikasi & kontrol Buka/Tutup datar langsung di permukaan.
                if (stall != null) ...[
                  const SizedBox(height: KcSpacing.lg),
                  const OwnerHairlineDivider(),
                  const SizedBox(height: KcSpacing.md),
                  OwnerAdaptiveHeaderPair(
                    wrapBelowWidth: 230,
                    wrapAboveTextScale: 1.35,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    leading: Text(
                      'Status Publikasi',
                      style: textTheme.titleMedium,
                    ),
                    trailing: OwnerStatusDotText(
                      label: stall.isListed
                          ? 'Diterbitkan'
                          : 'Belum Diterbitkan',
                      tone: stall.isListed
                          ? KcStatusTone.success
                          : KcStatusTone.warning,
                      textStyle: textTheme.labelLarge,
                    ),
                  ),
                  const SizedBox(height: KcSpacing.xs),
                  if (!stall.isListed) ...[
                    Text(
                      eligibility.canPublish
                          ? 'Profil lengkap dan tersedia ${eligibility.availableMenuCount} menu. Siap diterbitkan (status awal Tutup).'
                          : 'Prasyarat terbit: profil wajib lengkap dan minimal 1 menu Tersedia (saat ini ${eligibility.availableMenuCount}).',
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: KcSpacing.sm),
                    if (!eligibility.canPublish &&
                        widget.onOpenMenus != null) ...[
                      ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: KcSizes.minimumTouchTarget,
                        ),
                        child: OutlinedButton(
                          onPressed: widget.onOpenMenus,
                          child: const Text('Siapkan Menu'),
                        ),
                      ),
                      const SizedBox(height: KcSpacing.xs),
                    ],
                    KcPrimaryButton(
                      label: 'Terbitkan Kantin',
                      isLoading: widget.isSaving,
                      onPressed: eligibility.canPublish
                          ? _confirmPublish
                          : null,
                    ),
                  ] else ...[
                    OwnerAdaptiveHeaderPair(
                      wrapBelowWidth: 230,
                      wrapAboveTextScale: 1.35,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      leading: Text(
                        'Status Operasional',
                        style: textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      trailing: OwnerStatusDotText(
                        label: stall.isOpen ? 'Buka' : 'Tutup',
                        tone: stall.isOpen
                            ? KcStatusTone.success
                            : KcStatusTone.neutral,
                        textStyle: textTheme.bodyMedium,
                      ),
                    ),
                    const SizedBox(height: KcSpacing.xs),
                    Text(
                      'Kantin terbit tidak dapat di-unpublish. Atur penerimaan pesanan melalui Buka/Tutup manual.',
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: KcSpacing.sm),
                    // UI-002 visual hierarchy; perilaku UI-009 tetap
                    // memanggil onToggleOpen langsung tanpa sheet baru.
                    OwnerStallToggleButton(
                      isOpen: stall.isOpen,
                      isLoading: widget.isSaving,
                      onPressed: () => widget.onToggleOpen(!stall.isOpen),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
