import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

class AuthChromeSafariBrowser extends ChromeSafariBrowser {
  final VoidCallback? onClosedCallback;

  AuthChromeSafariBrowser({this.onClosedCallback});

  @override
  void onClosed() {
    onClosedCallback?.call();
    super.onClosed();
  }
}

class AuthBrowserHelper {
  static final AuthBrowserHelper _instance = AuthBrowserHelper._internal();
  factory AuthBrowserHelper() => _instance;
  AuthBrowserHelper._internal();

  AuthChromeSafariBrowser? _browser;
  Timer? _sessionCheckTimer;
  Set<String> _initialCookieKeys = {};

  Future<void> openGoogleAuth({
    required WebUri url,
    required VoidCallback onAuthCompleted,
  }) async {
    await closeAuthBrowser();

    try {
      final initialCookies = await CookieManager.instance().getCookies(
        url: WebUri("https://bullyapp.com.pe"),
      );
      _initialCookieKeys = initialCookies.map((c) => '${c.name}=${c.value}').toSet();
    } catch (e) {
      _initialCookieKeys = {};
    }

    _browser = AuthChromeSafariBrowser(
      onClosedCallback: () {
        _stopSessionCheckTimer();
        onAuthCompleted();
      },
    );

    await _browser!.open(
      url: url,
      settings: ChromeSafariBrowserSettings(
        shareState: CustomTabsShareState.SHARE_STATE_OFF,
        barCollapsingEnabled: true,
        dismissButtonStyle: DismissButtonStyle.CLOSE,
        showTitle: true,
      ),
    );

    _startSessionCheckTimer();
  }

  void _startSessionCheckTimer() {
    _stopSessionCheckTimer();
    _sessionCheckTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      try {
        final currentCookies = await CookieManager.instance().getCookies(
          url: WebUri("https://bullyapp.com.pe"),
        );

        final bool hasRememberCookie = currentCookies.any((c) => c.name.startsWith('remember_web'));
        final currentCookieKeys = currentCookies.map((c) => '${c.name}=${c.value}').toSet();

        // Si se generó la cookie remember_web o cambiaron las cookies de sesión
        final bool sessionChanged = hasRememberCookie || 
            currentCookieKeys.difference(_initialCookieKeys).isNotEmpty;

        if (sessionChanged) {
          debugPrint("🔑 [AuthBrowserHelper] Sesión detectada tras login con Google. Cerrando pestaña...");
          await closeAuthBrowser();
        }
      } catch (e) {
        debugPrint("Error verificando cookies de sesión: $e");
      }
    });
  }

  void _stopSessionCheckTimer() {
    _sessionCheckTimer?.cancel();
    _sessionCheckTimer = null;
  }

  Future<void> closeAuthBrowser() async {
    _stopSessionCheckTimer();
    if (_browser != null) {
      try {
        await _browser!.close();
      } catch (e) {
        debugPrint("Error closing AuthChromeSafariBrowser: $e");
      }
      _browser = null;
    }
  }
}
