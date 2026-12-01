import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

class UpdateService {
  static const String _latestReleaseApiUrl =
      'https://api.github.com/repos/devani7/jejak-ingat/releases/latest';
  static const String _fallbackReleasePageUrl =
      'https://github.com/devani7/jejak-ingat/releases/latest';

  static Future<String> getCurrentVersion() async {
    final info = await PackageInfo.fromPlatform();
    return info.version;
  }

  static bool _isNewerVersion(String latest, String current) {
    final latestParts = latest
        .replaceAll(RegExp(r'[^0-9.]'), '')
        .split('.')
        .map((e) => int.tryParse(e) ?? 0)
        .toList();
    final currentParts = current
        .replaceAll(RegExp(r'[^0-9.]'), '')
        .split('.')
        .map((e) => int.tryParse(e) ?? 0)
        .toList();

    final maxLength = latestParts.length > currentParts.length
        ? latestParts.length
        : currentParts.length;

    for (int i = 0; i < maxLength; i++) {
      final l = i < latestParts.length ? latestParts[i] : 0;
      final c = i < currentParts.length ? currentParts[i] : 0;
      if (l > c) return true;
      if (l < c) return false;
    }
    return false;
  }

  static Future<void> checkForUpdate(
    BuildContext context, {
    bool showNoUpdateMessage = false,
  }) async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersion = packageInfo.version;

      final response = await http.get(
        Uri.parse(_latestReleaseApiUrl),
        headers: {'Accept': 'application/vnd.github+json'},
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final rawTag = (data['tag_name'] ?? '').toString().trim();
        final latestVersion = rawTag.replaceFirst(RegExp(r'^[vV]'), '');
        final notes = (data['body'] ?? '').toString().trim().isNotEmpty
            ? data['body'].toString().trim()
            : 'Pembaruan fitur dan peningkatan performa aplikasi.';

        // Cari file .apk langsung di dalam lampiran (assets) release tersebut
        String apkUrl = (data['html_url'] ?? _fallbackReleasePageUrl).toString();
        final assets = data['assets'];
        if (assets is List) {
          for (final asset in assets) {
            if (asset is Map &&
                (asset['name'] ?? '').toString().toLowerCase().endsWith('.apk')) {
              apkUrl = (asset['browser_download_url'] ?? apkUrl).toString();
              break;
            }
          }
        }

        if (latestVersion.isNotEmpty &&
            _isNewerVersion(latestVersion, currentVersion)) {
          if (!context.mounted) return;
          _showUpdateDialog(
            context: context,
            currentVersion: currentVersion,
            latestVersion: latestVersion,
            apkUrl: apkUrl,
            notes: notes,
          );
        } else if (showNoUpdateMessage && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Aplikasi sudah versi terbaru (v$currentVersion).'),
              duration: const Duration(seconds: 2),
            ),
          );
        }
      } else if (showNoUpdateMessage && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Belum ada rilis baru atau gagal mengecek update.'),
          ),
        );
      }
    } catch (_) {
      if (showNoUpdateMessage && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Tidak dapat terhubung ke server GitHub.'),
          ),
        );
      }
    }
  }

  static void _showUpdateDialog({
    required BuildContext context,
    required String currentVersion,
    required String latestVersion,
    required String apkUrl,
    required String notes,
  }) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.system_update, color: Colors.pink, size: 42),
        title: const Text('Pembaruan Tersedia!'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Versi terpasang: v$currentVersion\nVersi terbaru: v$latestVersion',
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              const Text(
                'Catatan rilis:',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 4),
              Text(
                notes,
                style: const TextStyle(fontSize: 13),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Nanti Saja'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.download, size: 18),
            label: const Text('Update Sekarang'),
            onPressed: () async {
              Navigator.pop(dialogContext);
              await launchUrl(
                Uri.parse(apkUrl),
                mode: LaunchMode.externalApplication,
              );
            },
          ),
        ],
      ),
    );
  }
}