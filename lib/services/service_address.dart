import 'package:cloud_firestore/cloud_firestore.dart';

import 'analysis_service.dart';

/// The analysis service's current address.
///
/// The laptop's start script (`../sonus/tools/run_public.py`) publishes its
/// tunnel address in Firestore (`config/service`) and removes it when it
/// stops. With nothing published, the emulator's address for the laptop is
/// used. Read from the server each time, so a restarted tunnel is found
/// without restarting the app.
Future<Uri> publishedServiceUrl() async {
  final doc = await FirebaseFirestore.instance
      .doc('config/service')
      .get(const GetOptions(source: Source.server));
  final url = doc.data()?['url'];
  return url is String && url.startsWith('https://')
      ? Uri.parse(url)
      : emulatorUrl;
}
