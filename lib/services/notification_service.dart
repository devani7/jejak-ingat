import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import '../models/activity_model.dart';

@pragma('vm:entry-point')
void notificationTapBackground(NotificationResponse response) async {
  await Hive.initFlutter();
  final box = await Hive.openBox('activitiesBox');
  final settingsBox = await Hive.openBox('settingsBox');
  await NotificationService.handleAction(response, box, settingsBox);
}

class NotificationService {
  static final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();
  static final FlutterTts _tts = FlutterTts();
  static final AudioPlayer _musicPlayer = AudioPlayer();

  static final StreamController<String> onNotificationClicked =
      StreamController<String>.broadcast();
  static String? pendingLaunchPayload;

  static String _getUserName([Box? settingsBox]) {
    if (settingsBox != null) {
      return settingsBox.get('userName', defaultValue: 'Wilda');
    }
    if (Hive.isBoxOpen('settingsBox')) {
      return Hive.box('settingsBox').get('userName', defaultValue: 'Wilda');
    }
    return 'Wilda';
  }

  static String _getCustomNotifPrefix([Box? settingsBox]) {
    if (settingsBox != null) {
      return settingsBox.get('customNotifPrefix', defaultValue: '');
    }
    if (Hive.isBoxOpen('settingsBox')) {
      return Hive.box('settingsBox').get('customNotifPrefix', defaultValue: '');
    }
    return '';
  }

  static String _getSoundMode([Box? settingsBox]) {
    if (settingsBox != null) {
      return settingsBox.get('soundMode', defaultValue: 'default');
    }
    if (Hive.isBoxOpen('settingsBox')) {
      return Hive.box('settingsBox').get('soundMode', defaultValue: 'default');
    }
    return 'default';
  }

  static String _getCustomMusicPath([Box? settingsBox]) {
    if (settingsBox != null) {
      return settingsBox.get('customMusicPath', defaultValue: '');
    }
    if (Hive.isBoxOpen('settingsBox')) {
      return Hive.box('settingsBox').get('customMusicPath', defaultValue: '');
    }
    return '';
  }

  static String _buildPersonalTitle(String name, [Box? settingsBox]) {
    final customPrefix = _getCustomNotifPrefix(settingsBox).trim();
    if (customPrefix.isNotEmpty) {
      return customPrefix.replaceAll('{nama}', name);
    }

    final templates = [
      '$name, sudah ingat atau belum?',
      'Halo $name, jangan lupa ya!',
      '$name, waktunya ini nih:',
      'Pengingat buat $name!',
      'Eits $name, sudah ingat belum nih?',
    ];
    return templates[Random().nextInt(templates.length)];
  }

  static Future<void> speakText(String text) async {
    final mode = _getSoundMode();
    if (mode == 'vibrate') return;

    await _tts.setLanguage('id-ID');
    await _tts.setSpeechRate(0.48);
    await _tts.setPitch(1.05);
    await _tts.speak(text);
  }

  static Future<void> playCustomMusicIfNeeded() async {
    final mode = _getSoundMode();
    final path = _getCustomMusicPath();
    if (mode == 'custom' && path.isNotEmpty && File(path).existsSync()) {
      await _musicPlayer.stop();
      await _musicPlayer.setReleaseMode(ReleaseMode.loop);
      await _musicPlayer.play(DeviceFileSource(path));
    }
  }

  static Future<void> stopCustomMusic() async {
    await _musicPlayer.stop();
  }

  static Future<void> init() async {
    tz.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Jakarta'));

    await _tts.setLanguage('id-ID');

    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/launcher_icon');

    const InitializationSettings initSettings =
        InitializationSettings(android: androidSettings);

    await _notifications.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) async {
        final box = Hive.box('activitiesBox');
        final settingsBox = Hive.box('settingsBox');
        await handleAction(response, box, settingsBox);
      },
      onDidReceiveBackgroundNotificationResponse: notificationTapBackground,
    );

    final launchDetails =
        await _notifications.getNotificationAppLaunchDetails();
    if (launchDetails?.didNotificationLaunchApp ?? false) {
      final payload = launchDetails?.notificationResponse?.payload;
      if (payload != null && payload.isNotEmpty) {
        pendingLaunchPayload = payload;
      }
    }

    final androidImplementation =
        _notifications.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    await androidImplementation?.requestNotificationsPermission();
    await androidImplementation?.requestExactAlarmsPermission();

    await scheduleDailyCheckIns();
  }

  static Future<void> handleAction(
      NotificationResponse response, Box box, Box settingsBox) async {
    await stopCustomMusic();
    final String? activityId = response.payload;
    if (activityId == null || !box.containsKey(activityId)) return;

    final rawData = box.get(activityId) as Map;
    final item = ActivityItem.fromMap(rawData);
    final userName = _getUserName(settingsBox);

    if (response.actionId == 'action_done') {
      item.isDone = true;
      item.completedTime = DateTime.now();
      await box.put(item.id, item.toMap());
      await cancelReminder(item.notifId);
    } else if (response.actionId == 'action_snooze') {
      final newTime = DateTime.now().add(Duration(minutes: item.snoozeMinutes));
      item.scheduledTime = newTime;
      await box.put(item.id, item.toMap());
      await scheduleReminder(
        id: item.notifId,
        activityId: item.id,
        title: item.title,
        scheduledTime: newTime,
        isAlarm: item.isAlarm,
        snoozeMinutes: item.snoozeMinutes,
        customUserName: userName,
        settingsBox: settingsBox,
      );
    } else {
      onNotificationClicked.add(activityId);
      await speakText(
          '$userName, sudah ingat atau belum? Jangan lupa ${item.title}');
    }
  }

  static Future<void> scheduleReminder({
    required int id,
    required String activityId,
    required String title,
    required DateTime scheduledTime,
    bool isAlarm = true,
    int snoozeMinutes = 15,
    String? customUserName,
    Box? settingsBox,
  }) async {
    if (scheduledTime.isBefore(DateTime.now())) return;

    final userName = customUserName ?? _getUserName(settingsBox);
    final personalTitle = _buildPersonalTitle(userName, settingsBox);
    final soundMode = _getSoundMode(settingsBox);
    final vibrationPattern = Int64List.fromList([0, 800, 400, 800, 400, 1000]);

    final bool isVibrateOnly = soundMode == 'vibrate';
    final bool isDefaultSound = soundMode == 'default';

    final String channelId = isVibrateOnly
        ? 'jejak_getar_only_v3'
        : (isAlarm ? 'jejak_suara_alarm_v3' : 'jejak_suara_notif_v3');

    final String channelName = isVibrateOnly
        ? 'Pengingat Hanya Getar'
        : (isAlarm ? 'Alarm Suara Pengingat' : 'Notif Suara Pengingat');

    final androidDetails = AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: 'Pengingat kegiatan untuk $userName',
      importance: Importance.max,
      priority: Priority.max,
      playSound: !isVibrateOnly,
      sound: isDefaultSound
          ? const RawResourceAndroidNotificationSound('suara_wilda')
          : null,
      enableVibration: true,
      vibrationPattern: (isAlarm || isVibrateOnly) ? vibrationPattern : null,
      fullScreenIntent: isAlarm,
      category: AndroidNotificationCategory.alarm,
      audioAttributesUsage: AudioAttributesUsage.alarm,
      actions: <AndroidNotificationAction>[
        const AndroidNotificationAction(
          'action_done',
          'Sudah Selesai',
          showsUserInterface: false,
          cancelNotification: true,
        ),
        AndroidNotificationAction(
          'action_snooze',
          'Tunda $snoozeMinutes Menit',
          showsUserInterface: false,
          cancelNotification: true,
        ),
      ],
    );

    await _notifications.zonedSchedule(
      id: id,
      title: personalTitle,
      body: title,
      scheduledDate: tz.TZDateTime.from(scheduledTime, tz.local),
      payload: activityId,
      notificationDetails: NotificationDetails(android: androidDetails),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
    );
  }

  static Future<void> scheduleDailyCheckIns() async {
    final userName = _getUserName();
    final settingsBox =
        Hive.isBoxOpen('settingsBox') ? Hive.box('settingsBox') : null;

    final int mHour = settingsBox?.get('morningHour', defaultValue: 6) ?? 6;
    final int mMin = settingsBox?.get('morningMinute', defaultValue: 0) ?? 0;
    final int aHour = settingsBox?.get('afternoonHour', defaultValue: 13) ?? 13;
    final int aMin = settingsBox?.get('afternoonMinute', defaultValue: 0) ?? 0;
    final int eHour = settingsBox?.get('eveningHour', defaultValue: 20) ?? 20;
    final int eMin = settingsBox?.get('eveningMinute', defaultValue: 0) ?? 0;

    await cancelReminder(99900);
    await cancelReminder(99901);
    await cancelReminder(99902);

    await _scheduleDailyAt(
      id: 99900,
      hour: mHour,
      minute: mMin,
      title: 'Selamat pagi $userName! Mau ngapain hari ini?',
      body: 'Yuk catat rencana kegiatanmu hari ini sebelum kelupaan!',
    );
    await _scheduleDailyAt(
      id: 99901,
      hour: aHour,
      minute: aMin,
      title: 'Hai $userName, siang ini sudah ngapain aja?',
      body: 'Jangan lupa catat atau lapor foto kegiatan yang sudah selesai ya!',
    );
    await _scheduleDailyAt(
      id: 99902,
      hour: eHour,
      minute: eMin,
      title: '$userName, cek kegiatan hari ini yuk!',
      body:
          'Apa saja yang sudah terlaksana hari ini? Simpan jejak & fotonya biar ingat.',
    );
  }

  static Future<void> _scheduleDailyAt({
    required int id,
    required int hour,
    required int minute,
    required String title,
    required String body,
  }) async {
    final now = tz.TZDateTime.now(tz.local);
    var scheduledDate =
        tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);
    if (scheduledDate.isBefore(now)) {
      scheduledDate = scheduledDate.add(const Duration(days: 1));
    }

    final soundMode = _getSoundMode();
    final bool isVibrateOnly = soundMode == 'vibrate';
    final bool isDefaultSound = soundMode == 'default';

    await _notifications.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: scheduledDate,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          isVibrateOnly ? 'jejak_checkin_getar_v3' : 'jejak_checkin_suara_v3',
          'Pengingat Check-in Harian',
          channelDescription:
              'Pengingat pagi, siang, dan malam untuk mencatat aktivitas',
          importance: Importance.max,
          priority: Priority.max,
          playSound: !isVibrateOnly,
          sound: isDefaultSound
              ? const RawResourceAndroidNotificationSound('suara_wilda')
              : null,
          enableVibration: true,
          category: AndroidNotificationCategory.alarm,
          audioAttributesUsage: AudioAttributesUsage.alarm,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

  static Future<void> cancelReminder(int id) async {
    await _notifications.cancel(id: id);
  }
}