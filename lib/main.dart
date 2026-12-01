import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'screens/home_screen.dart';
import 'services/notification_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Hive.initFlutter();
  await Hive.openBox('activitiesBox');
  final settingsBox = await Hive.openBox('settingsBox');

  if (!settingsBox.containsKey('userName')) {
    await settingsBox.put('userName', 'Wilda');
  }
  if (!settingsBox.containsKey('customNotifPrefix')) {
    await settingsBox.put('customNotifPrefix', '');
  }
  if (!settingsBox.containsKey('soundMode')) {
    await settingsBox.put('soundMode', 'default');
  }
  if (!settingsBox.containsKey('customMusicPath')) {
    await settingsBox.put('customMusicPath', '');
  }
  if (!settingsBox.containsKey('morningHour')) {
    await settingsBox.put('morningHour', 6);
    await settingsBox.put('morningMinute', 0);
  }
  if (!settingsBox.containsKey('afternoonHour')) {
    await settingsBox.put('afternoonHour', 13);
    await settingsBox.put('afternoonMinute', 0);
  }
  if (!settingsBox.containsKey('eveningHour')) {
    await settingsBox.put('eveningHour', 20);
    await settingsBox.put('eveningMinute', 0);
  }

  await NotificationService.init();

  runApp(const JejakIngatApp());
}

class JejakIngatApp extends StatelessWidget {
  const JejakIngatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Jejak Ingat',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.pink,
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}