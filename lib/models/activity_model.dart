class ActivityItem {
  String id;
  int notifId;
  String title;
  DateTime? scheduledTime;
  DateTime? completedTime;
  bool isDone;
  bool isAlarm;
  int snoozeMinutes;
  String? imagePath;

  ActivityItem({
    required this.id,
    required this.notifId,
    required this.title,
    this.scheduledTime,
    this.completedTime,
    this.isDone = false,
    this.isAlarm = true,
    this.snoozeMinutes = 15,
    this.imagePath,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'notifId': notifId,
      'title': title,
      'scheduledTime': scheduledTime?.toIso8601String(),
      'completedTime': completedTime?.toIso8601String(),
      'isDone': isDone,
      'isAlarm': isAlarm,
      'snoozeMinutes': snoozeMinutes,
      'imagePath': imagePath,
    };
  }

  factory ActivityItem.fromMap(Map<dynamic, dynamic> map) {
    return ActivityItem(
      id: map['id'],
      notifId: map['notifId'] ?? 0,
      title: map['title'],
      scheduledTime: map['scheduledTime'] != null
          ? DateTime.parse(map['scheduledTime'])
          : null,
      completedTime: map['completedTime'] != null
          ? DateTime.parse(map['completedTime'])
          : null,
      isDone: map['isDone'] ?? false,
      isAlarm: map['isAlarm'] ?? true,
      snoozeMinutes: map['snoozeMinutes'] ?? 15,
      imagePath: map['imagePath'],
    );
  }
}