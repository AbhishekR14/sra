import 'package:flutter/foundation.dart';

const associationName = 'Singapura Layout Residents Welfare Association';
const shortName = 'Singapura Layout RWA';

const _apiUrl = String.fromEnvironment('API_URL');

/// Address of the website, which also hosts the API. The website itself uses
/// whatever address it was opened from.
final String siteUrl = kIsWeb && _apiUrl.isEmpty ? Uri.base.origin : _apiUrl;

const firebaseApiKey = String.fromEnvironment('FIREBASE_API_KEY');
const firebaseAppId = String.fromEnvironment('FIREBASE_APP_ID');
const firebaseProjectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
const firebaseSenderId = String.fromEnvironment('FIREBASE_SENDER_ID');
