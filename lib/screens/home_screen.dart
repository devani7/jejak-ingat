import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:url_launcher/url_launcher.dart';
import '../models/activity_model.dart';
import '../services/notification_service.dart';
import '../services/update_service.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final Box _box = Hive.box('activitiesBox');
  final Box _settingsBox = Hive.box('settingsBox');
  final ImagePicker _picker = ImagePicker();
  int _selectedIndex = 0;

  Timer? _realtimeChecker;
  StreamSubscription<String>? _notifClickSub;
  final Set<String> _shownPopupIds = {};
  bool _isDialogOpen = false;
  String _appVersion = '1.0.0';

  final List<String> _quickRoutines = [
    'Kunci pintu',
    'Matikan kompor / keran',
    'Cabut charger',
    'Minum obat / vitamin',
    'Bawa dompet & kunci',
  ];

  String get _userName => _settingsBox.get('userName', defaultValue: 'Wilda');
  String get _customNotifPrefix =>
      _settingsBox.get('customNotifPrefix', defaultValue: '');
  String get _soundMode => _settingsBox.get('soundMode', defaultValue: 'default');
  String get _customMusicPath =>
      _settingsBox.get('customMusicPath', defaultValue: '');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadAppVersion();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handleInitialOrOverduePopups();
    });

    _notifClickSub =
        NotificationService.onNotificationClicked.stream.listen((activityId) {
      _showDueNowPopupById(activityId);
    });

    _realtimeChecker = Timer.periodic(const Duration(seconds: 2), (_) {
      _checkExactDueActivities();
    });
  }

  Future<void> _loadAppVersion() async {
    final info = await PackageInfo.fromPlatform();
    if (mounted) {
      setState(() {
        _appVersion = info.version;
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _realtimeChecker?.cancel();
    _notifClickSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkOverdueOnOpen();
    }
  }

  void _handleInitialOrOverduePopups() async {
    if (NotificationService.pendingLaunchPayload != null) {
      final id = NotificationService.pendingLaunchPayload!;
      NotificationService.pendingLaunchPayload = null;
      _showDueNowPopupById(id);
    } else {
      _checkOverdueOnOpen();
    }
    if (mounted) {
      await UpdateService.checkForUpdate(context);
    }
  }

  void _checkOverdueOnOpen() {
    if (_isDialogOpen || !mounted) return;

    final now = DateTime.now();
    final overdueItems = _box.values
        .map((e) => ActivityItem.fromMap(e as Map))
        .where((item) =>
            !item.isDone &&
            item.scheduledTime != null &&
            item.scheduledTime!.isBefore(now))
        .toList()
      ..sort((a, b) => a.scheduledTime!.compareTo(b.scheduledTime!));

    if (overdueItems.isEmpty) return;

    for (final item in overdueItems) {
      _shownPopupIds.add(item.id);
    }

    _isDialogOpen = true;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded,
            color: Colors.deepOrange, size: 40),
        title: Text('Hai $_userName, Ada yang Terlewat!'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Ada ${overdueItems.length} kegiatan yang sudah lewat waktunya nih. Yuk laporkan kalau sudah dikerjakan:',
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: overdueItems.length,
                  separatorBuilder: (_, __) => const Divider(height: 12),
                  itemBuilder: (context, index) {
                    final item = overdueItems[index];
                    final timeStr =
                        DateFormat('dd MMM, HH:mm').format(item.scheduledTime!);
                    return Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 14),
                              ),
                              Text(
                                'Jadwal: $timeStr',
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.red),
                              ),
                            ],
                          ),
                        ),
                        FilledButton(
                          onPressed: () {
                            Navigator.pop(context);
                            _isDialogOpen = false;
                            _showCompletionReportDialog(existingItem: item);
                          },
                          child: const Text('Laporkan'),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Nanti Dulu'),
          ),
        ],
      ),
    ).then((_) => _isDialogOpen = false);
  }

  void _checkExactDueActivities() {
    if (_isDialogOpen || !mounted) return;
    final now = DateTime.now();

    for (final raw in _box.values) {
      final item = ActivityItem.fromMap(raw as Map);
      if (!item.isDone &&
          item.scheduledTime != null &&
          !_shownPopupIds.contains(item.id)) {
        final diff = now.difference(item.scheduledTime!).inSeconds;
        if (diff >= 0 && diff <= 30) {
          _showDueNowPopup(item);
          break;
        }
      }
    }
  }

  void _showDueNowPopupById(String activityId) {
    if (!_box.containsKey(activityId)) return;
    final item = ActivityItem.fromMap(_box.get(activityId) as Map);
    if (!item.isDone) {
      _showDueNowPopup(item);
    }
  }

  void _showDueNowPopup(ActivityItem item) {
    if (_isDialogOpen || !mounted) return;
    _shownPopupIds.add(item.id);
    _isDialogOpen = true;

    if (_soundMode == 'custom') {
      NotificationService.playCustomMusicIfNeeded();
    } else if (_soundMode == 'default') {
      NotificationService.speakText(
          '$_userName, waktunya ${item.title}. Sudah dikerjakan atau belum?');
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.alarm_on, color: Colors.pink, size: 42),
        title: Text('Waktunya Sekarang, $_userName!'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              item.title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'Sudah selesai dilakukan atau mau ditunda dulu?',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Colors.grey),
            ),
          ],
        ),
        actionsAlignment: MainAxisAlignment.spaceEvenly,
        actions: [
          OutlinedButton(
            onPressed: () {
              NotificationService.stopCustomMusic();
              final newTime =
                  DateTime.now().add(Duration(minutes: item.snoozeMinutes));
              item.scheduledTime = newTime;
              _box.put(item.id, item.toMap());
              _shownPopupIds.remove(item.id);
              NotificationService.scheduleReminder(
                id: item.notifId,
                activityId: item.id,
                title: item.title,
                scheduledTime: newTime,
                isAlarm: item.isAlarm,
                snoozeMinutes: item.snoozeMinutes,
              );
              Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                    content: Text('Ditunda ${item.snoozeMinutes} menit lagi')),
              );
            },
            child: Text('Tunda ${item.snoozeMinutes}m'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.camera_alt, size: 18),
            label: const Text('Selesai & Lapor'),
            onPressed: () {
              NotificationService.stopCustomMusic();
              Navigator.pop(context);
              _isDialogOpen = false;
              _showCompletionReportDialog(existingItem: item);
            },
          ),
        ],
      ),
    ).then((_) {
      NotificationService.stopCustomMusic();
      _isDialogOpen = false;
    });
  }

  void _savePlan(
    String title,
    DateTime reminderTime, {
    ActivityItem? editingItem,
    bool isAlarm = true,
    int snoozeMinutes = 15,
  }) {
    if (editingItem != null) {
      NotificationService.cancelReminder(editingItem.notifId);
      _shownPopupIds.remove(editingItem.id);

      editingItem.title = title;
      editingItem.scheduledTime = reminderTime;
      editingItem.isAlarm = isAlarm;
      editingItem.snoozeMinutes = snoozeMinutes;

      _box.put(editingItem.id, editingItem.toMap());

      NotificationService.scheduleReminder(
        id: editingItem.notifId,
        activityId: editingItem.id,
        title: title,
        scheduledTime: reminderTime,
        isAlarm: isAlarm,
        snoozeMinutes: snoozeMinutes,
      );

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Rencana berhasil diperbarui!'),
          duration: Duration(seconds: 2),
        ),
      );
    } else {
      final String id = DateTime.now().millisecondsSinceEpoch.toString();
      final int notifId = DateTime.now().millisecondsSinceEpoch.remainder(100000);

      final newItem = ActivityItem(
        id: id,
        notifId: notifId,
        title: title,
        scheduledTime: reminderTime,
        completedTime: null,
        isDone: false,
        isAlarm: isAlarm,
        snoozeMinutes: snoozeMinutes,
      );

      _box.put(id, newItem.toMap());

      NotificationService.scheduleReminder(
        id: notifId,
        activityId: id,
        title: title,
        scheduledTime: reminderTime,
        isAlarm: isAlarm,
        snoozeMinutes: snoozeMinutes,
      );

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Rencana dicatat! Nanti $_userName diingatkan.'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<String> _saveImagePermanently(String sourcePath) async {
    try {
      final File sourceFile = File(sourcePath);
      final Directory appDir = Directory(Hive.box('activitiesBox').path!).parent;
      final Directory photoDir = Directory('${appDir.path}/jejak_photos');
      if (!await photoDir.exists()) {
        await photoDir.create(recursive: true);
      }
      final String fileName =
          'foto_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final File savedFile = await sourceFile.copy('${photoDir.path}/$fileName');
      return savedFile.path;
    } catch (_) {
      return sourcePath;
    }
  }

  void _showCompletionReportDialog(
      {ActivityItem? existingItem, String? routineTitle}) {
    String? reportImagePath;
    bool isLoadingPhoto = false;
    final String displayTitle =
        existingItem?.title ?? routineTitle ?? 'Kegiatan';

    _isDialogOpen = true;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> pickReportPhoto(ImageSource source) async {
            if (isLoadingPhoto) return;
            setDialogState(() => isLoadingPhoto = true);
            try {
              final XFile? photo = await _picker.pickImage(
                source: source,
                imageQuality: 65,
                maxWidth: 1080,
                maxHeight: 1080,
              );
              if (photo != null) {
                final permanentPath = await _saveImagePermanently(photo.path);
                if (dialogContext.mounted) {
                  setDialogState(() {
                    reportImagePath = permanentPath;
                    isLoadingPhoto = false;
                  });
                }
              } else {
                if (dialogContext.mounted) {
                  setDialogState(() => isLoadingPhoto = false);
                }
              }
            } catch (e) {
              if (dialogContext.mounted) {
                setDialogState(() => isLoadingPhoto = false);
                ScaffoldMessenger.of(this.context).showSnackBar(
                  SnackBar(content: Text('Gagal memuat foto: $e')),
                );
              }
            }
          }

          return Dialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Laporan Kegiatan Selesai',
                      style:
                          TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Kegiatan: "$displayTitle"',
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Mau lampirkan foto bukti buat $_userName supaya ingat?',
                      style:
                          TextStyle(fontSize: 13, color: Colors.grey.shade700),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: isLoadingPhoto
                                ? null
                                : () => pickReportPhoto(ImageSource.camera),
                            icon: const Icon(Icons.camera_alt, size: 18),
                            label: const Text('Kamera'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: isLoadingPhoto
                                ? null
                                : () => pickReportPhoto(ImageSource.gallery),
                            icon: const Icon(Icons.photo_library, size: 18),
                            label: const Text('Galeri'),
                          ),
                        ),
                      ],
                    ),
                    if (isLoadingPhoto) ...[
                      const SizedBox(height: 16),
                      const Center(child: CircularProgressIndicator()),
                    ],
                    if (!isLoadingPhoto &&
                        reportImagePath != null &&
                        File(reportImagePath!).existsSync()) ...[
                      const SizedBox(height: 14),
                      Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: SizedBox(
                              height: 180,
                              width: double.infinity,
                              child: Image.file(
                                File(reportImagePath!),
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Container(
                                  color: Colors.grey.shade200,
                                  alignment: Alignment.center,
                                  child: const Text('Pratinjau foto siap'),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 6,
                            top: 6,
                            child: GestureDetector(
                              onTap: () =>
                                  setDialogState(() => reportImagePath = null),
                              child: const CircleAvatar(
                                radius: 15,
                                backgroundColor: Colors.black54,
                                child: Icon(Icons.close,
                                    size: 16, color: Colors.white),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('Batal'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          icon: const Icon(Icons.check, size: 18),
                          label: Text(reportImagePath != null
                              ? 'Kirim Laporan Foto'
                              : 'Selesai Tanpa Foto'),
                          onPressed: isLoadingPhoto
                              ? null
                              : () {
                                  if (existingItem != null) {
                                    existingItem.isDone = true;
                                    existingItem.completedTime = DateTime.now();
                                    existingItem.imagePath = reportImagePath;
                                    _box.put(
                                        existingItem.id, existingItem.toMap());
                                    NotificationService.cancelReminder(
                                        existingItem.notifId);
                                  } else if (routineTitle != null) {
                                    final String id = DateTime.now()
                                        .millisecondsSinceEpoch
                                        .toString();
                                    final newLog = ActivityItem(
                                      id: id,
                                      notifId: 0,
                                      title: routineTitle,
                                      completedTime: DateTime.now(),
                                      isDone: true,
                                      imagePath: reportImagePath,
                                    );
                                    _box.put(id, newLog.toMap());
                                  }

                                  Navigator.pop(dialogContext);
                                  ScaffoldMessenger.of(this.context)
                                      .showSnackBar(
                                    SnackBar(
                                      content: Text(
                                          'Mantap $_userName! Laporan masuk ke Jejak.'),
                                      duration: const Duration(seconds: 2),
                                    ),
                                  );
                                },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ).then((_) => _isDialogOpen = false);
  }

  void _deleteActivity(ActivityItem item) {
    NotificationService.cancelReminder(item.notifId);
    _box.delete(item.id);
  }

  void _showFullImage(String imagePath, String title) {
    showDialog(
      context: context,
      builder: (context) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppBar(
              title: Text(title, style: const TextStyle(fontSize: 16)),
              automaticallyImplyLeading: false,
              actions: [
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            Image.file(File(imagePath), fit: BoxFit.contain),
          ],
        ),
      ),
    );
  }

  Future<void> _launchExternalLink(String urlString) async {
    final Uri uri = Uri.parse(urlString);
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tidak dapat membuka tautan')),
        );
      }
    }
  }

  void _showSettingsDialog() {
    final nameController = TextEditingController(text: _userName);
    final customNotifController =
        TextEditingController(text: _customNotifPrefix);
    String selectedSoundMode = _soundMode;
    String selectedMusicPath = _customMusicPath;

    TimeOfDay morningTime = TimeOfDay(
      hour: _settingsBox.get('morningHour', defaultValue: 6),
      minute: _settingsBox.get('morningMinute', defaultValue: 0),
    );
    TimeOfDay afternoonTime = TimeOfDay(
      hour: _settingsBox.get('afternoonHour', defaultValue: 13),
      minute: _settingsBox.get('afternoonMinute', defaultValue: 0),
    );
    TimeOfDay eveningTime = TimeOfDay(
      hour: _settingsBox.get('eveningHour', defaultValue: 20),
      minute: _settingsBox.get('eveningMinute', defaultValue: 0),
    );

    String formatTime(TimeOfDay t) =>
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> pickMusicFile() async {
            final result = await FilePicker.platform.pickFiles(
              type: FileType.audio,
            );
            if (result != null && result.files.single.path != null) {
              setDialogState(() {
                selectedMusicPath = result.files.single.path!;
              });
            }
          }

          String musicFileName = selectedMusicPath.isNotEmpty
              ? selectedMusicPath.split(Platform.pathSeparator).last
              : 'Belum ada musik dipilih';

          return AlertDialog(
            title: const Text('Pengaturan Aplikasi'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Nama panggilan:',
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      hintText: 'Misal: Wilda',
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text('Kalimat judul notifikasi custom:',
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  TextField(
                    controller: customNotifController,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      hintText: 'Kosongkan untuk sapaan otomatis',
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Gunakan {nama} untuk menyisipkan nama otomatis.\nContoh: "{nama}, jangan sampai lupa ya!"',
                    style: TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                  const SizedBox(height: 16),
                  const Text('Jadwal Check-in Harian (Tap untuk ubah):',
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Pagi:', style: TextStyle(fontSize: 13)),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.access_time, size: 16),
                        label: Text(formatTime(morningTime)),
                        onPressed: () async {
                          final picked = await showTimePicker(
                            context: context,
                            initialTime: morningTime,
                          );
                          if (picked != null) {
                            setDialogState(() => morningTime = picked);
                          }
                        },
                      ),
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Siang:', style: TextStyle(fontSize: 13)),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.access_time, size: 16),
                        label: Text(formatTime(afternoonTime)),
                        onPressed: () async {
                          final picked = await showTimePicker(
                            context: context,
                            initialTime: afternoonTime,
                          );
                          if (picked != null) {
                            setDialogState(() => afternoonTime = picked);
                          }
                        },
                      ),
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Malam:', style: TextStyle(fontSize: 13)),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.access_time, size: 16),
                        label: Text(formatTime(eveningTime)),
                        onPressed: () async {
                          final picked = await showTimePicker(
                            context: context,
                            initialTime: eveningTime,
                          );
                          if (picked != null) {
                            setDialogState(() => eveningTime = picked);
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text('Mode Audio Notifikasi:',
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('Suara Bawaan'),
                    value: 'default',
                    groupValue: selectedSoundMode,
                    onChanged: (val) =>
                        setDialogState(() => selectedSoundMode = val!),
                  ),
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('Pakai Musik / Audio Sendiri'),
                    value: 'custom',
                    groupValue: selectedSoundMode,
                    onChanged: (val) =>
                        setDialogState(() => selectedSoundMode = val!),
                  ),
                  if (selectedSoundMode == 'custom') ...[
                    Padding(
                      padding: const EdgeInsets.only(left: 12, bottom: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          OutlinedButton.icon(
                            onPressed: pickMusicFile,
                            icon: const Icon(Icons.music_note, size: 18),
                            label: const Text('Pilih File Musik HP'),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'File: $musicFileName',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.pink),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('Hanya Getar (Tanpa Suara)'),
                    value: 'vibrate',
                    groupValue: selectedSoundMode,
                    onChanged: (val) =>
                        setDialogState(() => selectedSoundMode = val!),
                  ),
                  const Divider(height: 24),

                  // Kartu Dukungan Kopi, DANA & Direct WA (Tanpa Nama)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.pink.shade50,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.pink.shade100),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Suka dengan aplikasinya? Yuk traktir kopi buat pembuatnya atau mau request fitur baru?',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.black87,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.pink.shade100),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.account_balance_wallet,
                                  size: 16, color: Colors.blue),
                              const SizedBox(width: 6),
                              const Expanded(
                                child: Text(
                                  'DANA: 083836791049',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.black87,
                                  ),
                                ),
                              ),
                              InkWell(
                                onTap: () {
                                  Clipboard.setData(const ClipboardData(
                                      text: '083836791049'));
                                  ScaffoldMessenger.of(this.context)
                                      .showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                          'Nomor DANA 083836791049 disalin!'),
                                      duration: Duration(seconds: 2),
                                    ),
                                  );
                                },
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  child: Text(
                                    'Salin',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.pink,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: Colors.green.shade800,
                              side: BorderSide(color: Colors.green.shade300),
                            ),
                            icon: const Icon(Icons.chat,
                                size: 16, color: Colors.green),
                            label: const Text(
                              'Direct WA',
                              style: TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                            onPressed: () => _launchExternalLink(
                                'https://wa.me/6283836791049'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Tombol Cek Update Manual (Ala DompetKu) & Info Versi
                  Center(
                    child: Column(
                      children: [
                        TextButton.icon(
                          onPressed: () {
                            Navigator.pop(dialogContext);
                            UpdateService.checkForUpdate(
                              this.context,
                              showNoUpdateMessage: true,
                            );
                          },
                          icon: const Icon(Icons.system_update_alt, size: 16),
                          label: const Text('Cek Update Aplikasi',
                              style: TextStyle(fontSize: 12)),
                        ),
                        Text(
                          'Jejak Ingat v$_appVersion oleh Dev_Art.studio',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.grey,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: () async {
                  if (nameController.text.trim().isNotEmpty) {
                    await _settingsBox.put(
                        'userName', nameController.text.trim());
                  }
                  await _settingsBox.put(
                      'customNotifPrefix', customNotifController.text.trim());
                  await _settingsBox.put('soundMode', selectedSoundMode);
                  await _settingsBox.put(
                      'customMusicPath', selectedMusicPath);

                  await _settingsBox.put('morningHour', morningTime.hour);
                  await _settingsBox.put('morningMinute', morningTime.minute);
                  await _settingsBox.put('afternoonHour', afternoonTime.hour);
                  await _settingsBox.put(
                      'afternoonMinute', afternoonTime.minute);
                  await _settingsBox.put('eveningHour', eveningTime.hour);
                  await _settingsBox.put('eveningMinute', eveningTime.minute);

                  await NotificationService.scheduleDailyCheckIns();
                  setState(() {});
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                },
                child: const Text('Simpan'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showPlanFormSheet({ActivityItem? editingItem}) {
    final bool isEditing = editingItem != null;
    final TextEditingController titleController =
        TextEditingController(text: isEditing ? editingItem.title : '');
    final stt.SpeechToText speech = stt.SpeechToText();
    bool isListening = false;

    DateTime selectedTime = isEditing && editingItem.scheduledTime != null
        ? editingItem.scheduledTime!
        : DateTime.now().add(const Duration(minutes: 15));
    String selectedPreset = isEditing ? 'custom' : '15m';
    bool isAlarm = isEditing ? editingItem.isAlarm : true;
    int snoozeMinutes = isEditing ? editingItem.snoozeMinutes : 15;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            Future<void> toggleVoiceInput() async {
              if (!isListening) {
                bool available = await speech.initialize(
                  onStatus: (status) {
                    if (status == 'done' || status == 'notListening') {
                      if (context.mounted) {
                        setModalState(() => isListening = false);
                      }
                    }
                  },
                  onError: (_) {
                    if (context.mounted) {
                      setModalState(() => isListening = false);
                    }
                  },
                );
                if (available) {
                  setModalState(() => isListening = true);
                  speech.listen(
                    localeId: 'id_ID',
                    onResult: (result) {
                      setModalState(() {
                        titleController.text = result.recognizedWords;
                        titleController.selection = TextSelection.fromPosition(
                          TextPosition(offset: titleController.text.length),
                        );
                      });
                    },
                  );
                }
              } else {
                await speech.stop();
                setModalState(() => isListening = false);
              }
            }

            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom + 20,
                left: 20,
                right: 20,
                top: 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isEditing
                          ? 'Edit Rencana ($_userName)'
                          : 'Catat Rencana Baru ($_userName)',
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isEditing
                          ? 'Ubah judul kegiatan atau jadwal pengingatnya'
                          : 'Nanti kalau sudah selesai, baru laporan pakai foto ya!',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: titleController,
                            autofocus: false,
                            decoration: InputDecoration(
                              hintText: isListening
                                  ? 'Silakan bicara sekarang...'
                                  : 'Misal: Beli token listrik, Kunci pintu...',
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        CircleAvatar(
                          radius: 26,
                          backgroundColor:
                              isListening ? Colors.redAccent : Colors.pink,
                          child: IconButton(
                            icon: Icon(
                              isListening ? Icons.mic : Icons.mic_none,
                              color: Colors.white,
                            ),
                            tooltip: 'Input Suara',
                            onPressed: toggleVoiceInput,
                          ),
                        ),
                      ],
                    ),
                    if (isListening)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text(
                          'Mendengarkan suara... ucapkan rencanamu',
                          style:
                              TextStyle(fontSize: 12, color: Colors.redAccent),
                        ),
                      ),
                    const SizedBox(height: 14),
                    const Text('Kapan diingatkan?',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('15 Menit'),
                          selected: selectedPreset == '15m',
                          onSelected: (_) {
                            setModalState(() {
                              selectedPreset = '15m';
                              selectedTime = DateTime.now()
                                  .add(const Duration(minutes: 15));
                            });
                          },
                        ),
                        ChoiceChip(
                          label: const Text('1 Jam'),
                          selected: selectedPreset == '1h',
                          onSelected: (_) {
                            setModalState(() {
                              selectedPreset = '1h';
                              selectedTime =
                                  DateTime.now().add(const Duration(hours: 1));
                            });
                          },
                        ),
                        ChoiceChip(
                          label: const Text('Besok 08:00'),
                          selected: selectedPreset == 'tomorrow',
                          onSelected: (_) {
                            final now = DateTime.now();
                            setModalState(() {
                              selectedPreset = 'tomorrow';
                              selectedTime = DateTime(
                                  now.year, now.month, now.day + 1, 8, 0);
                            });
                          },
                        ),
                        ActionChip(
                          avatar: const Icon(Icons.access_time, size: 16),
                          label: Text(
                            selectedPreset == 'custom'
                                ? DateFormat('dd MMM, HH:mm')
                                    .format(selectedTime)
                                : 'Pilih Jam',
                          ),
                          onPressed: () async {
                            final date = await showDatePicker(
                              context: context,
                              initialDate: selectedTime.isAfter(DateTime.now())
                                  ? selectedTime
                                  : DateTime.now(),
                              firstDate: DateTime.now(),
                              lastDate:
                                  DateTime.now().add(const Duration(days: 365)),
                            );
                            if (date != null && context.mounted) {
                              final time = await showTimePicker(
                                context: context,
                                initialTime:
                                    TimeOfDay.fromDateTime(selectedTime),
                              );
                              if (time != null) {
                                setModalState(() {
                                  selectedPreset = 'custom';
                                  selectedTime = DateTime(
                                    date.year,
                                    date.month,
                                    date.day,
                                    time.hour,
                                    time.minute,
                                  );
                                });
                              }
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text('Jenis Peringatan:',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            avatar: Icon(Icons.alarm,
                                size: 18,
                                color: isAlarm ? Colors.red : Colors.grey),
                            label: const Text('Alarm Suara'),
                            selected: isAlarm,
                            onSelected: (_) =>
                                setModalState(() => isAlarm = true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ChoiceChip(
                            avatar:
                                const Icon(Icons.notifications_none, size: 18),
                            label: const Text('Notif Suara'),
                            selected: !isAlarm,
                            onSelected: (_) =>
                                setModalState(() => isAlarm = false),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Text('Kalau ditunda:',
                            style: TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(width: 10),
                        DropdownButton<int>(
                          value: snoozeMinutes,
                          items: const [
                            DropdownMenuItem(
                                value: 5, child: Text('5 menit lagi')),
                            DropdownMenuItem(
                                value: 15, child: Text('15 menit lagi')),
                            DropdownMenuItem(
                                value: 30, child: Text('30 menit lagi')),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setModalState(() => snoozeMinutes = val);
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: FilledButton(
                        onPressed: () async {
                          if (isListening) await speech.stop();
                          if (titleController.text.trim().isEmpty) return;

                          _savePlan(
                            titleController.text.trim(),
                            selectedTime,
                            editingItem: editingItem,
                            isAlarm: isAlarm,
                            snoozeMinutes: snoozeMinutes,
                          );
                          if (context.mounted) Navigator.pop(context);
                        },
                        child: Text(isEditing
                            ? 'Simpan Perubahan Rencana'
                            : 'Simpan Rencana & Pasang Pengingat'),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          children: [
            Text(
              'Jejak Ingat • $_userName',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Text(
              _selectedIndex == 0
                  ? 'Daftar yang Akan Dilakukan'
                  : 'Jejak & Laporan Foto',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Pengaturan',
            onPressed: _showSettingsDialog,
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
            color: Colors.pink.withOpacity(0.06),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tap jika $_userName baru saja menyelesaikan ini (Lapor Foto):',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.pink),
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _quickRoutines.map((routine) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ActionChip(
                          avatar: const Icon(Icons.camera_alt_outlined,
                              size: 16, color: Colors.pink),
                          label: Text(routine,
                              style: const TextStyle(fontSize: 12)),
                          onPressed: () => _showCompletionReportDialog(
                              routineTitle: routine),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: _box.listenable(),
              builder: (context, Box box, _) {
                final allItems = box.values
                    .map((e) => ActivityItem.fromMap(e as Map))
                    .toList();

                final plans = allItems.where((item) => !item.isDone).toList()
                  ..sort((a, b) => (a.scheduledTime ?? DateTime.now())
                      .compareTo(b.scheduledTime ?? DateTime.now()));

                final history = allItems.where((item) => item.isDone).toList()
                  ..sort((a, b) => (b.completedTime ?? DateTime.now())
                      .compareTo(a.completedTime ?? DateTime.now()));

                if (_selectedIndex == 0) {
                  return _buildPlanList(plans);
                } else {
                  return _buildHistoryList(history);
                }
              },
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showPlanFormSheet(),
        icon: const Icon(Icons.add),
        label: const Text('Catat Rencana'),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) =>
            setState(() => _selectedIndex = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.notifications_active_outlined),
            selectedIcon: Icon(Icons.notifications_active),
            label: 'Rencana',
          ),
          NavigationDestination(
            icon: Icon(Icons.history_outlined),
            selectedIcon: Icon(Icons.history),
            label: 'Jejak',
          ),
        ],
      ),
    );
  }

  Widget _buildPlanList(List<ActivityItem> plans) {
    if (plans.isEmpty) {
      return Center(
        child: Text(
          'Belum ada rencana nih, $_userName.\nTekan "Catat Rencana" sebelum lupa!',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.grey, fontSize: 16),
        ),
      );
    }

    final now = DateTime.now();
    final overduePlans = plans
        .where((p) => p.scheduledTime != null && p.scheduledTime!.isBefore(now))
        .toList();
    final upcomingPlans = plans
        .where(
            (p) => p.scheduledTime == null || !p.scheduledTime!.isBefore(now))
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
      children: [
        if (overduePlans.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: Colors.deepOrange.shade50,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.deepOrange.shade200, width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: Colors.deepOrange.withOpacity(0.1),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.warning_amber_rounded,
                        color: Colors.deepOrange, size: 20),
                    const SizedBox(width: 6),
                    Text(
                      'TERLEWAT (${overduePlans.length}) • YUK LAPORKAN!',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        color: Colors.deepOrange,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ...overduePlans
                    .map((item) => _buildPlanCard(item, isOverdue: true)),
              ],
            ),
          ),
        ],
        if (upcomingPlans.isNotEmpty) ...[
          if (overduePlans.isNotEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 8, left: 4),
              child: Text(
                'Jadwal Mendatang:',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey),
              ),
            ),
          ...upcomingPlans
              .map((item) => _buildPlanCard(item, isOverdue: false)),
        ],
      ],
    );
  }

  Widget _buildPlanCard(ActivityItem item, {required bool isOverdue}) {
    final timeStr = item.scheduledTime != null
        ? DateFormat('dd MMM, HH:mm').format(item.scheduledTime!)
        : 'Tanpa jadwal';

    return Card(
      elevation: isOverdue ? 2 : 1,
      color: isOverdue ? Colors.white : null,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isOverdue
                            ? 'Terlewat sejak: $timeStr'
                            : 'Pengingat: $timeStr',
                        style: TextStyle(
                          fontSize: 12,
                          color: isOverdue ? Colors.red : Colors.grey.shade700,
                          fontWeight:
                              isOverdue ? FontWeight.w600 : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon:
                      const Icon(Icons.volume_up, size: 21, color: Colors.pink),
                  tooltip: 'Bacakan dengan suara',
                  onPressed: () {
                    NotificationService.speakText(
                      '$_userName, sudah ingat atau belum? Jangan lupa ${item.title}',
                    );
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.edit_outlined,
                      size: 21, color: Colors.blueGrey),
                  tooltip: 'Edit Rencana',
                  onPressed: () => _showPlanFormSheet(editingItem: item),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline,
                      size: 21, color: Colors.redAccent),
                  tooltip: 'Hapus Rencana',
                  onPressed: () => _deleteActivity(item),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  backgroundColor: isOverdue
                      ? Colors.deepOrange.shade100
                      : Colors.pink.shade50,
                  foregroundColor: isOverdue
                      ? Colors.deepOrange.shade900
                      : Colors.pink.shade900,
                ),
                icon: const Icon(Icons.check_circle_outline, size: 18),
                label: const Text(
                  'Selesai / Lapor Foto',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                onPressed: () =>
                    _showCompletionReportDialog(existingItem: item),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryList(List<ActivityItem> history) {
    if (history.isEmpty) {
      return Center(
        child: Text(
          'Belum ada jejak kegiatan $_userName.\nSelesaikan rencana lalu kirim laporan fotonya!',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.grey, fontSize: 16),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
      itemCount: history.length,
      itemBuilder: (context, index) {
        final item = history[index];
        final doneStr = item.completedTime != null
            ? DateFormat('dd MMM yyyy • HH:mm').format(item.completedTime!)
            : '-';
        final hasPhoto =
            item.imagePath != null && File(item.imagePath!).existsSync();

        return Card(
          color: Colors.pink.shade50.withOpacity(0.5),
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: const Icon(Icons.check_circle, color: Colors.pink),
            title: Text(
              item.title,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Terlaksana: $doneStr'),
                if (hasPhoto)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: GestureDetector(
                      onTap: () => _showFullImage(item.imagePath!, item.title),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(
                          File(item.imagePath!),
                          height: 80,
                          width: 110,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            trailing: IconButton(
              icon:
                  const Icon(Icons.delete_outline, size: 20, color: Colors.grey),
              onPressed: () => _deleteActivity(item),
            ),
          ),
        );
      },
    );
  }
}