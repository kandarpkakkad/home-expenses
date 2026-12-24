import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'edit_sheet.dart';
import 'format.dart';

/// The family's rentals (rental cycles) and which one is current – loaded by the app shell
/// from /api/agreement. Screens default to the current rented place; older places are a tap away.
List<Json> _rentals = const [];
int? _currentRentalId;
List<Json> get rentals => _rentals;
int? get currentRentalId => _currentRentalId;
Json? rentalById(int? id) => _rentals.where((h) => h['id'] == id).firstOrNull;
void setRentals(List<Json> list, int? current) {
  _rentals = List.unmodifiable(list);
  _currentRentalId = current;
}

/// A rented home's details: address, landlord and map pin (the home's name lives on the home).
final placeFields = [
  const Field('address_line', 'Flat / building', FieldType.text),
  const Field('area', 'Area', FieldType.text),
  const Field('city', 'City', FieldType.text),
  const Field('pincode', 'PIN code', FieldType.text),
  const Field('landlord_name', 'Landlord name', FieldType.text),
  const Field('landlord_phone', 'Landlord phone', FieldType.text),
  const Field('map_url', 'Google Maps link', FieldType.text, help: 'In Google Maps: Share → Copy link. Or use "Set map pin to my location" on the Rent tab while at home.'),
  const Field('notes', 'Notes', FieldType.text, multiline: true),
];

/// How a rented place is named on screen: its address (old data may only have a nickname).
String placeName(Json r) {
  final a = [r['address_line'], r['area']].where((x) => x != null && '$x'.trim().isNotEmpty).join(', ');
  if (a.isNotEmpty) return a;
  final n = (r['nickname'] as String?)?.trim() ?? '';
  return n.isEmpty || n == 'Current home' || n == 'Rented place' ? 'Address not added yet' : n;
}

String placeAddress(Json h) => [h['address_line'], h['area'], [h['city'], h['pincode']].where((x) => x != null && '$x'.isNotEmpty).join(' ')]
    .where((x) => x != null && '$x'.trim().isNotEmpty).join(', ');

String rentalCycle(Json h) => h['start'] == null ? 'No rent periods yet' : '${dateLabel(h['start'] as String)} – ${dateLabel(h['end'] as String)}';

Future<void> openLink(BuildContext context, String url) async {
  if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) && context.mounted) showError(context, "Couldn't open $url");
}

Future<void> callNumber(BuildContext context, String phone) => openLink(context, 'tel:${phone.replaceAll(RegExp(r'[^0-9+]'), '')}');

/// Asks for the location once and saves a Google Maps pin for the home.
Future<void> pinMyLocation(BuildContext context, Json home, {String resource = 'rentals'}) async {
  final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
    title: const Text('Set the map pin here?'),
    content: Text(home['map_url'] == null
        ? "Saves where you are right now as this home's location on Google Maps. Do this while you're at the home."
        : "Replaces the home's current map pin with where you are right now. Do this only while you're at the home."),
    actions: [
      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Use my location')),
    ],
  ));
  if (ok != true || !context.mounted) return;
  try {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      if (context.mounted) showError(context, 'Location permission is off – paste a Google Maps link instead');
      return;
    }
    final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high));
    final url = 'https://www.google.com/maps?q=${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}';
    await api.put('/api/$resource/${home['id']}', {'map_url': url});
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Map pin saved')));
  } catch (e) {
    if (context.mounted) showError(context, "Couldn't get your location: $e");
  }
}

/// A home of the family (household): name, rented or owned, and – for an owned home – its address and map pin.
/// (A rented home's address lives with its rented place on the Rent screen.)
final homeFields = [
  const Field('name', 'Home name (e.g. Bengaluru home)', FieldType.text, required: true),
  const Field('ownership', 'Rented or owned', FieldType.choice, options: ['rented', 'owned'], required: true),
  const Field('address_line', 'Flat / building', FieldType.text),
  const Field('area', 'Area', FieldType.text),
  const Field('city', 'City', FieldType.text),
  const Field('pincode', 'PIN code', FieldType.text),
  const Field('map_url', 'Google Maps link', FieldType.text),
  const Field('notes', 'Notes', FieldType.text, multiline: true),
];
