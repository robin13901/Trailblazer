import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

/// The app's only UI locale. Trailblazer is German-only, so Material/Cupertino
/// built-ins (date pickers, "Abbrechen", month names, tooltips) are forced to
/// German regardless of the device language.
const Locale kAppLocale = Locale('de');

/// Locales the app declares support for (German only).
const List<Locale> kAppSupportedLocales = [kAppLocale];

/// Delegates that localize the Material, Widgets and Cupertino libraries.
const List<LocalizationsDelegate<Object>> kAppLocalizationsDelegates = [
  GlobalMaterialLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
];
