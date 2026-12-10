/// Abstract seam for OS-level file platform operations:
/// export (share sheet) and import (file picker).
///
/// Isolates all platform-channel code to `FilePickerPlatformAdapter` so the
/// backup/restore UI and its widget tests never touch a platform channel.
///
/// Pattern mirrors `BackgroundGeolocationFacade` — prod adapter wraps the
/// real packages; tests inject `FakeFilePlatform`.
abstract interface class FilePlatform {
  /// Opens the OS document picker filtered to `.trailblazer` files.
  ///
  /// Returns the picked file path, or `null` if the user cancelled.
  Future<String?> pickBackupFile();

  /// Opens the OS document picker for an OdoStat backup (`.odostat`).
  ///
  /// Unfiltered on purpose (like OdoStat's own restore picker): the iOS
  /// document picker greys out extensions without a declared UTI, and the
  /// importer validates the picked file anyway. Returns null on cancel.
  Future<String?> pickOdoStatFile();

  /// Hands [path] to the OS share sheet (iOS UIActivityViewController /
  /// Android ACTION_SEND).
  ///
  /// Returns `true` if the share sheet reported success.
  Future<bool> shareFile(String path, {String? subject});
}
