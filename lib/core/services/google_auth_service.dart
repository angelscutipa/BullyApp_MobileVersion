import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

class GoogleAuthResult {
  final bool success;
  final String? idToken;
  final String? accessToken;
  final String? email;
  final String? displayName;
  final String? photoUrl;
  final String? errorMessage;

  GoogleAuthResult({
    required this.success,
    this.idToken,
    this.accessToken,
    this.email,
    this.displayName,
    this.photoUrl,
    this.errorMessage,
  });
}

class GoogleAuthService {
  static final GoogleAuthService _instance = GoogleAuthService._internal();
  factory GoogleAuthService() => _instance;
  GoogleAuthService._internal();

  final GoogleSignIn _googleSignIn = GoogleSignIn(
    clientId: !kIsWeb && Platform.isIOS
        ? '1058329572231-set57h6b1qqp7a9qgvflcrolrph1nksf.apps.googleusercontent.com'
        : null,
    serverClientId: '1058329572231-5bn3nva45vp3salts6pmos2an4pvf961.apps.googleusercontent.com',
    scopes: ['email', 'profile'],
  );

  Future<GoogleAuthResult> signIn() async {
    try {
      debugPrint("🔐 [GoogleAuthService] Iniciando Google Sign-In nativo (iOS: ${!kIsWeb && Platform.isIOS})...");
      if (await _googleSignIn.isSignedIn()) {
        await _googleSignIn.signOut();
      }

      final GoogleSignInAccount? account = await _googleSignIn.signIn();
      if (account == null) {
        debugPrint("ℹ️ [GoogleAuthService] Usuario canceló el selector de Google.");
        return GoogleAuthResult(
          success: false,
          errorMessage: 'Selección de cuenta cancelada por el usuario.',
        );
      }

      final GoogleSignInAuthentication auth = await account.authentication;

      debugPrint("✅ [GoogleAuthService] Usuario autenticado de forma nativa:");
      debugPrint("Email: ${account.email}");
      debugPrint("Nombre: ${account.displayName}");
      debugPrint("Tokens -> accessToken: ${auth.accessToken != null && auth.accessToken!.isNotEmpty}, idToken: ${auth.idToken != null && auth.idToken!.isNotEmpty}");

      return GoogleAuthResult(
        success: true,
        idToken: auth.idToken,
        accessToken: auth.accessToken,
        email: account.email,
        displayName: account.displayName,
        photoUrl: account.photoUrl,
      );
    } catch (e) {
      debugPrint("❌ [GoogleAuthService] Error durante el inicio de sesión nativo con Google: $e");
      return GoogleAuthResult(
        success: false,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> signOut() async {
    try {
      await _googleSignIn.signOut();
    } catch (e) {
      debugPrint("Error al cerrar sesión de Google: $e");
    }
  }
}
