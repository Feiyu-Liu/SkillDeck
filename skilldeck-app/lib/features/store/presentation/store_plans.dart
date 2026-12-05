import 'package:flutter/services.dart';
import 'package:skills_manager/app/staging_build.dart';
import 'package:url_launcher/url_launcher.dart';

Future<void> openStorePlans() async {
  try {
    await launchUrl(
      Uri.parse('$skillDeckWebsiteOrigin/pricing'),
      mode: LaunchMode.externalApplication,
    );
  } on PlatformException {
    // The system browser could not be opened.
  }
}
