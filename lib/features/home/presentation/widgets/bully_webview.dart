import 'dart:collection';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/constants/js_injections.dart';
import '../../../../core/services/google_auth_service.dart';
import '../../../../core/utils/auth_browser_helper.dart';
import '../../../auth/data/datasources/login_remote_data_source.dart';

class BullyWebView extends StatelessWidget {
  static bool _isGoogleSignInInProgress = false;

  final String initialUrl;
  final Function(InAppWebViewController) onWebViewCreated;
  final Function(String, InAppWebViewController?) onUrlChanged;
  final Function(bool) onLoadingChanged;
  final Function(bool) onErrorOccurred;
  final Function(Map<String, dynamic>)? onTokenReceived;

  const BullyWebView({
    super.key,
    required this.initialUrl,
    required this.onWebViewCreated,
    required this.onUrlChanged,
    required this.onLoadingChanged,
    required this.onErrorOccurred,
    this.onTokenReceived,
  });

  bool _isGoogleOAuthUrl(Uri uri) {
    final String lowerUrl = uri.toString().toLowerCase();
    final String host = uri.host.toLowerCase();
    return (lowerUrl.contains("bullyapp.com.pe/auth/google") &&
            !lowerUrl.contains("/auth/google/callback")) ||
        host.contains("accounts.google") ||
        (host.contains("google.com") &&
            (lowerUrl.contains("oauth") || lowerUrl.contains("signin")));
  }

  @override
  Widget build(BuildContext context) {
    final int footerSpacerPx =
        112 + MediaQuery.viewPaddingOf(context).bottom.round();
    final String footerSpacerScript =
        JSInjections.footerBottomPadding(footerSpacerPx);
    final bool isIOS = !kIsWeb && Platform.isIOS;

    return InAppWebView(
      initialUrlRequest: URLRequest(
        url: WebUri(initialUrl),
      ),
      initialSettings: InAppWebViewSettings(
        useShouldOverrideUrlLoading: true,
        userAgent: isIOS
            ? 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1'
            : 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
        javaScriptEnabled: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        cacheMode: CacheMode.LOAD_DEFAULT,
        thirdPartyCookiesEnabled: true,
        sharedCookiesEnabled: true,
        supportMultipleWindows: false,
        javaScriptCanOpenWindowsAutomatically: true,
        allowsBackForwardNavigationGestures: true,
        transparentBackground: false,
        disableDefaultErrorPage: true,
        overScrollMode: OverScrollMode.NEVER,
        allowFileAccessFromFileURLs: true,
        allowUniversalAccessFromFileURLs: true,
        useHybridComposition: true,
        mediaPlaybackRequiresUserGesture: false,
        useOnDownloadStart: true,
      ),
      initialUserScripts: UnmodifiableListView<UserScript>([
        UserScript(
          source: JSInjections.hideWebFooter,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          forMainFrameOnly: true,
        ),
        UserScript(
          source: footerSpacerScript,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          forMainFrameOnly: true,
        ),
      ]),
      onPermissionRequest: (controller, request) async {
        return PermissionResponse(
          resources: request.resources,
          action: PermissionResponseAction.GRANT,
        );
      },
      onDownloadStartRequest: (controller, downloadRequest) async {
        if (await canLaunchUrl(downloadRequest.url)) {
          await launchUrl(downloadRequest.url,
              mode: LaunchMode.externalApplication);
        }
      },
      onWebViewCreated: (controller) {
        controller.addJavaScriptHandler(
          handlerName: 'onTokenReceived',
          callback: (args) {
            if (args.isNotEmpty && args[0] is Map) {
              final Map<String, dynamic> tokenData = Map<String, dynamic>.from(args[0] as Map);
              onTokenReceived?.call(tokenData);
            }
          },
        );
        onWebViewCreated(controller);
      },
      onUpdateVisitedHistory: (controller, url, isReload) {
        if (url != null) {
          onUrlChanged(url.toString(), controller);
        }
      },
      onLoadStart: (controller, url) async {
        if (url != null) {
          if (_isGoogleOAuthUrl(url)) {
            debugPrint("🛡️ [BullyWebView] Respaldo onLoadStart interceptó Google OAuth: $url");
            await controller.stopLoading();
            _performNativeGoogleSignIn(controller);
            return;
          }
          onErrorOccurred(false);
          onLoadingChanged(true);
          onUrlChanged(url.toString(), controller);
        }
      },
      onCreateWindow: (controller, createWindowAction) async {
        final uri = createWindowAction.request.url;
        if (uri != null && _isGoogleOAuthUrl(uri)) {
          debugPrint("🛡️ [BullyWebView] onCreateWindow interceptó Google OAuth: $uri");
          _performNativeGoogleSignIn(controller);
          return false;
        }
        return false;
      },
      onLoadStop: (controller, url) async {
        if (url != null) {
          onLoadingChanged(false);
          onUrlChanged(url.toString(), controller);
        }

        // Meta Viewport Injection
        await controller.evaluateJavascript(source: JSInjections.metaViewport);

        // Anti "Descargar App" Injection
        await controller.evaluateJavascript(source: JSInjections.antiDownloadApp);

        // Ocultar Footer Web del sitio
        await controller.evaluateJavascript(source: JSInjections.hideWebFooter);

        // Espacio inferior para que el MenuFooter nativo no oculte contenido
        await controller.evaluateJavascript(source: footerSpacerScript);
      },
      onReceivedError: (controller, request, error) {
        final typeStr = error.type.toString().toUpperCase();
        final description = error.description.toUpperCase();
        if (typeStr.contains('CANCEL') ||
            description.contains('CANCEL') ||
            description.contains('-999')) {
          return;
        }
        if (request.isForMainFrame ?? true) {
          onErrorOccurred(true);
          onLoadingChanged(false);
        }
      },
      shouldOverrideUrlLoading: (controller, navigationAction) async {
        final uri = navigationAction.request.url;
        if (uri == null) return NavigationActionPolicy.ALLOW;

        final String urlStr = uri.toString();
        final String lowerUrl = urlStr.toLowerCase();
        final String host = uri.host.toLowerCase();

        // Bloqueo de YouTube
        if (lowerUrl.startsWith('https://www.youtube.com/')) {
          return NavigationActionPolicy.CANCEL;
        }

        // DETECCIÓN DE DESCARGAS
        final bool isDownloadableFile = lowerUrl.endsWith('.pdf') ||
            lowerUrl.endsWith('.jpg') ||
            lowerUrl.endsWith('.jpeg') ||
            lowerUrl.endsWith('.png') ||
            lowerUrl.endsWith('.zip') ||
            lowerUrl.contains('download');

        if (isDownloadableFile) {
          if (await canLaunchUrl(uri)) {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
            return NavigationActionPolicy.CANCEL;
          }
        }

        // DETECCIÓN Y AUTENTICACIÓN NATIVA CON GOOGLE
        // Interceptar intento de navegación a /auth/google o Google OAuth y desplegar el selector nativo de cuentas
        if (_isGoogleOAuthUrl(uri)) {
          debugPrint("🛡️ [BullyWebView] shouldOverrideUrlLoading interceptó Google OAuth: $urlStr");
          _performNativeGoogleSignIn(controller);
          return NavigationActionPolicy.CANCEL;
        }

        // Permitir rutas de la app y otros dominios de OAuth (Facebook, Apple)
        const String domain = "bullyapp.com.pe";
        final bool isOAuthDomain = host.contains("facebook.com") ||
            host.contains("facebook.net") ||
            host.contains("appleid.apple.com");

        final bool isAppDomain = host.isEmpty || host.contains(domain) || lowerUrl.startsWith('about:');

        // Redirigir a navegador externo solo si es un enlace ajeno a la app y NO es OAuth
        if (!isAppDomain && !isOAuthDomain) {
          if (await canLaunchUrl(uri)) {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
            return NavigationActionPolicy.CANCEL;
          }
        }

        return NavigationActionPolicy.ALLOW;
      },
    );
  }

  Future<void> _performNativeGoogleSignIn(InAppWebViewController controller) async {
    if (_isGoogleSignInInProgress) {
      debugPrint("⏳ [GoogleAuth] Ya existe un inicio de sesión con Google en curso, ignorando llamada duplicada.");
      return;
    }

    _isGoogleSignInInProgress = true;
    onLoadingChanged(true);
    try {
      final result = await GoogleAuthService().signIn();
      if (!result.success) {
        debugPrint("ℹ️ [GoogleAuth] Cancelado o error: ${result.errorMessage}");
        onLoadingChanged(false);
        return;
      }

      debugPrint("✅ [GoogleAuth] Autenticación nativa exitosa: ${result.email}");

      final authDataSource = AuthRemoteDataSource();
      final loginResponse = await authDataSource.loginWithGoogle(
        accessToken: result.accessToken,
        idToken: result.idToken,
      );

      if (loginResponse != null && loginResponse.token != null) {
        final String sanctumToken = loginResponse.token!;
        debugPrint("🔑 [GoogleAuth] Token Sanctum recibido de /mobile/auth/google: $sanctumToken");
        onTokenReceived?.call({
          'token': sanctumToken,
          'user': loginResponse.user,
        });

        final String encodedToken = Uri.encodeComponent(sanctumToken);
        final String bridgeUrl = "https://bullyapp.com.pe/auth/mobile-session?token=$encodedToken";
        debugPrint("🌐 [GoogleAuth] Iniciando sesión web en WebView vía: $bridgeUrl");

        await controller.loadUrl(
          urlRequest: URLRequest(
            url: WebUri(bridgeUrl),
            headers: {
              'Authorization': 'Bearer $sanctumToken',
            },
          ),
        );
      } else {
        debugPrint("⚠️ [GoogleAuth] /mobile/auth/google no devolvió un token válido.");
        onLoadingChanged(false);
      }
    } catch (e) {
      debugPrint("❌ [GoogleAuth] Error procesando login con backend: $e");
      onLoadingChanged(false);
    } finally {
      _isGoogleSignInInProgress = false;
    }
  }
}
