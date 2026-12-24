import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'edit_sheet.dart';
import 'format.dart';

/// The family's homes (rental cycles) and which one is current – loaded by the app shell
/// from /api/agreement. Screens default to the current home; older homes are a tap away.
List<Json> _homes = const [];
int? _currentHomeId;
List<Json> get homes => _homes;
int? get currentHomeId => _currentHomeId;
Json? homeById(int? id) => _homes.where((h) => h['id'] == id).firstOrNull;
void setHomes(List<Json> list, int? current) {
  _homes = List.unmodifiable(list);
  _currentHomeId = current;
}

final homeFields = [
  const Field('nickname', 'Nickname', FieldType.text, required: true),
  const Field('address_line', 'Flat / building', FieldType.text),
  const Field('area', 'Area', FieldType.text),
  const Field('city', 'City', FieldType.text),
  const Field('pincode', 'PIN code', FieldType.text),
  const Field('landlord_name', 'Landlord name', FieldType.text),
  const Field('landlord_phone', 'Landlord phone', FieldType.text),
  const Field('map_url', 'Google Maps link (Share → Copy link), or use "Pin my location" later', FieldType.text),
  const Field('notes', 'Notes', FieldType.text, multiline: true),
];

String homeAddress(Json h) => [h['address_line'], h['area'], [h['city'], h['pincode']].where((x) => x != null && '$x'.isNotEmpty).join(' ')]
    .where((x) => x != null && '$x'.trim().isNotEmpty).join(', ');

String homeCycle(Json h) => h['start'] == null ? 'No rent periods yet' : '${dateLabel(h['start'] as String)} – ${dateLabel(h['end'] as String)}';

Future<void> openLink(BuildContext context, String url) async {
  if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) && context.mounted) showError(context, "Couldn't open $url");
}

Future<void> callNumber(BuildContext context, String phone) => openLink(context, 'tel:${phone.replaceAll(RegExp(r'[^0-9+]'), '')}');

/// Asks for the location once and saves a Google Maps pin for the home.
Future<void> pinMyLocation(BuildContext context, Json home) async {
  try {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      if (context.mounted) showError(context, 'Location permission is off – paste a Google Maps link instead');
      return;
    }
    final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high));
    final url = 'https://www.google.com/maps?q=${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}';
    await api.put('/api/homes/${home['id']}', {'map_url': url});
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Map pin saved for this home')));
  } catch (e) {
    if (context.mounted) showError(context, "Couldn't get your location: $e");
  }
}
