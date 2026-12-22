import 'package:flutter/foundation.dart';

const associationName = 'Singapura Layout Residents Welfare Association';
const shortName = 'Singapura Layout RWA';

/// Places events are often held at, offered when creating an event.
const places = [
  (
    name: 'Singapura Layout Residents Welfare Association Hall',
    lat: 13.0748274,
    lng: 77.5387630,
    map: 'https://maps.app.goo.gl/WNUDBMaGAntjcCPj8',
  ),
];

const _apiUrl = String.fromEnvironment('API_URL');

/// Address of the website, which also hosts the API. The website itself uses
/// whatever address it was opened from.
final String siteUrl = kIsWeb && _apiUrl.isEmpty ? Uri.base.origin : _apiUrl;

const firebaseApiKey = String.fromEnvironment('FIREBASE_API_KEY');
const firebaseAppId = String.fromEnvironment('FIREBASE_APP_ID');
const firebaseProjectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
const firebaseSenderId = String.fromEnvironment('FIREBASE_SENDER_ID');
