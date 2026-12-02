import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:workmanager/workmanager.dart';

const String vaccineReminderTaskKey = 'vaccine_reminder_task';

/// Dispatcher global en segundo plano para WorkManager (Android).
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();

      if (kDebugMode) {
        print("⚙️ [WORKMANAGER] Tarea despertada en segundo plano: $task, Input: $inputData");
      }

      final int dogId = inputData?['dogId'] as int? ?? 9999;
      final String dogName = inputData?['dogName'] as String? ?? 'tu ejemplar';

      final FlutterLocalNotificationsPlugin localNotifications =
          FlutterLocalNotificationsPlugin();

      const androidSettings = AndroidInitializationSettings('@mipmap/launcher_icon');
      const iosSettings = DarwinInitializationSettings();
      const initSettings = InitializationSettings(android: androidSettings, iOS: iosSettings);

      await localNotifications.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          if (response.payload != null && response.payload!.isNotEmpty) {
            try {
              final Map<String, dynamic> data =
                  Map<String, dynamic>.from(jsonDecode(response.payload!));
              NotificationService.instance._processPayloadData(data);
            } catch (_) {}
          }
        },
      );

      const notificationDetails = NotificationDetails(
        android: AndroidNotificationDetails(
          'high_importance_channel',
          'Notificaciones Importantes',
          channelDescription: 'Canal principal para notificaciones de Bully App',
          importance: Importance.max,
          priority: Priority.high,
          icon: '@mipmap/launcher_icon',
          playSound: true,
          enableVibration: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      );

      final String payloadStr = jsonEncode({'animal_id': dogId});

      await localNotifications.show(
        dogId.hashCode,
        '💉 Recordatorio de Vacuna: $dogName',
        'Es momento de revisar o aplicar la próxima vacuna de $dogName.',
        notificationDetails,
        payload: payloadStr,
      );

      return true;
    } catch (e) {
      if (kDebugMode) {
        print("❌ [WORKMANAGER] Error en callbackDispatcher: $e");
      }
      return false;
    }
  });
}

/// Handler global para mensajes recibidos cuando la app está en segundo plano o cerrada.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  if (kDebugMode) {
    print("==================================================");
    print("📩 NOTIFICACIÓN RECIBIDA EN BACKGROUND");
    print("Message ID: ${message.messageId}");
    print("DATA (Payload completo): ${message.data}");
    print("==================================================");
  }
}

class NotificationService {
  static final NotificationService instance = NotificationService._internal();

  factory NotificationService() => instance;

  NotificationService._internal();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  static const MethodChannel _iosNotificationChannel =
      MethodChannel('com.petdeveloper.bullyapp/notifications');

  bool _isInitialized = false;
  static const String _iosApnsEnvPrefsKey = 'fcm_ios_apns_env_v2';
  final Set<int> _scheduledDogIds = {};

  /// Stream para notificar a la UI de URLs de destino al tocar notificaciones
  static final StreamController<String> selectNotificationStream =
      StreamController<String>.broadcast();

  /// Almacena una URL pendiente si la app fue abierta desde estado Terminated
  static String? pendingTargetUrl;

  /// Marca temporal del último clic en notificación para evitar que `resumed` sobrescriba la URL
  static DateTime? _lastNotificationNavigationAt;
  String? _lastDispatchedUrl;
  DateTime? _lastDispatchedAt;

  static void markNotificationNavigation() {
    _lastNotificationNavigationAt = DateTime.now();
  }

  static bool shouldSuppressResumeRedirect() {
    if (pendingTargetUrl != null && pendingTargetUrl!.isNotEmpty) {
      return true;
    }
    if (_lastNotificationNavigationAt != null &&
        DateTime.now().difference(_lastNotificationNavigationAt!) <
            const Duration(seconds: 8)) {
      return true;
    }
    return false;
  }

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'high_importance_channel',
    'Notificaciones Importantes',
    description: 'Canal principal para notificaciones de Bully App',
    importance: Importance.max,
  );

  /// Imprime un paso numerado en el rastreador de consola para identificar bloqueos.
  void _logStep(String message, bool success) {
    final icon = success ? "✅" : "❌";
    print("🔔 [RASTREADOR FCM] $icon $message");
  }

  /// Inicializa canales, listeners y captura de payload inicial rápido antes de runApp;
  /// deja el registro remoto de permisos/tokens ejecutándose en segundo plano sin bloquear la UI.
  Future<void> initialize() async {
    if (_isInitialized) return;
    _isInitialized = true;

    _logStep("PASO 1/9: Iniciando inicialización de NotificationService...", true);

    try {
      // 0. Inicializar zonas horarias
      tz.initializeTimeZones();

      // 0.5. Inicializar WorkManager en Android
      if (defaultTargetPlatform == TargetPlatform.android) {
        try {
          await Workmanager().initialize(callbackDispatcher);
          _logStep("PASO 0.5/9 [Android]: WorkManager inicializado.", true);
        } catch (e) {
          _logStep("Error inicializando WorkManager: $e", false);
        }
      }

      // 1. Asegurar registro de manejador en segundo plano
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      _logStep("PASO 2/9: Handler de segundo plano (Background) listo.", true);

      // 2. Inicializar Notificaciones Locales (desactivando solicitud duplicada en iOS)
      _logStep("PASO 3/9: Inicializando plugin de notificaciones locales...", true);
      const androidSettings =
          AndroidInitializationSettings('@mipmap/launcher_icon');
      const iosSettings = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      const initSettings = InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      );

      await _localNotifications.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          if (kDebugMode) {
            print("Notificación local presionada. Payload: ${response.payload}");
          }
          if (response.payload != null && response.payload!.isNotEmpty) {
            try {
              final Map<String, dynamic> data =
                  Map<String, dynamic>.from(jsonDecode(response.payload!));
              _processPayloadData(data);
            } catch (e) {
              if (kDebugMode) {
                print("Error al decodificar payload local: $e");
              }
            }
          }
        },
      );

      // Crear el canal de notificación de alta importancia en Android
      final androidPlugin = _localNotifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidPlugin != null) {
        await androidPlugin.createNotificationChannel(_channel);
      }

      // En iOS, restaurar AppDelegate como delegado principal tras inicializar flutter_local_notifications
      // y conectar el puente nativo para toques en Foreground, Background y Terminated (SceneDelegate).
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await _setupIosNativeNotificationBridge();
      }

      // Verificar si la app se abrió desde cerrada al tocar una notificación local
      try {
        final launchDetails =
            await _localNotifications.getNotificationAppLaunchDetails();
        final String? localLaunchPayload =
            launchDetails?.notificationResponse?.payload;
        if ((launchDetails?.didNotificationLaunchApp ?? false) &&
            localLaunchPayload != null &&
            localLaunchPayload.isNotEmpty) {
          final Map<String, dynamic> data =
              Map<String, dynamic>.from(jsonDecode(localLaunchPayload));
          _logStep("🚀 App abierta desde notificación local inicial", true);
          _processPayloadData(data);
        }
      } catch (_) {}

      _logStep("PASO 4/9: Notificaciones locales y puente nativo listos.", true);

      // 3. Configurar opciones de presentación en primer plano para iOS
      await _messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
      _logStep("PASO 5/9: Opciones de presentación en primer plano configuradas.", true);

      // 4. Escuchar notificaciones en primer plano (Foreground)
      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        _logStep(
          "📩 Notificación recibida en FOREGROUND (id: ${message.messageId})",
          true,
        );
        if (kDebugMode) {
          print("DATA (Payload completo): ${message.data}");
        }

        // En iOS, cuando la notificación trae bloque `notification`, el sistema ya
        // muestra el banner nativo gracias a setForegroundNotificationPresentationOptions.
        if (defaultTargetPlatform == TargetPlatform.iOS &&
            message.notification != null) {
          return;
        }

        showNotificationFromRemoteMessage(message);
      });

      // 5. Escuchar cuando el usuario toca la notificación con la app en segundo plano / foreground nativo
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        _logStep("👉 Notificación tocada por el usuario (onMessageOpenedApp)", true);
        if (kDebugMode) {
          print("DATA (Payload completo): ${message.data}");
        }
        _handleNotificationClick(message);
      });

      // Escuchar renovaciones de token (incluye entrega tardía de APNs en iOS)
      _messaging.onTokenRefresh.listen((newToken) async {
        _logStep("FCM Token renovado: $newToken", true);
        await subscribeToTopic('todos');
      });

      // 6. Respaldo FCM para notificación inicial desde estado Terminated
      try {
        final timeoutDuration = defaultTargetPlatform == TargetPlatform.iOS
            ? const Duration(milliseconds: 500)
            : const Duration(seconds: 2);
        final initialMessage = await _messaging
            .getInitialMessage()
            .timeout(timeoutDuration, onTimeout: () => null);
        if (initialMessage != null) {
          _logStep("🚀 App abierta mediante notificación inicial FCM (Terminated)", true);
          _handleNotificationClick(initialMessage);
        }
      } catch (e) {
        if (kDebugMode) {
          print("Sin mensaje inicial o timeout en getInitialMessage(): $e");
        }
      }
      _logStep("PASO 6/9: Escuchadores de eventos activos.", true);

      // 7-9. Solicitar permisos y registrar APNs/FCM en segundo plano sin congelar runApp
      unawaited(_completePermissionsAndTokenSetup());
    } catch (e) {
      _logStep("❌ ERROR FATAL en inicialización de NotificationService: $e", false);
    }
  }

  /// Conecta el canal nativo de iOS (AppDelegate / SceneDelegate) para recibir clics de notificaciones
  /// de forma confiable en cualquier estado de la aplicación.
  Future<void> _setupIosNativeNotificationBridge() async {
    _iosNotificationChannel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'onNotificationTapped' && call.arguments is Map) {
        final Map<String, dynamic> payload =
            Map<String, dynamic>.from(call.arguments as Map);
        _logStep("👉 [iOS Bridge] Clic en notificación recibido desde nativo", true);
        _processPayloadData(payload);
      }
    });

    try {
      await _iosNotificationChannel.invokeMethod('restoreNotificationDelegate');
      final dynamic initialPayload = await _iosNotificationChannel
          .invokeMethod('getInitialNotificationPayload');
      if (initialPayload is Map && initialPayload.isNotEmpty) {
        final Map<String, dynamic> payload =
            Map<String, dynamic>.from(initialPayload);
        _logStep("🚀 [iOS Bridge] Payload inicial capturado al abrir app cerrada", true);
        _processPayloadData(payload);
      }
    } catch (e) {
      _logStep("Aviso consultando puente nativo iOS de notificaciones: $e", false);
    }
  }

  /// Ejecuta solicitud de permisos y obtención de tokens APNs/FCM sin bloquear la apertura de la UI.
  Future<void> _completePermissionsAndTokenSetup() async {
    try {
      _logStep("PASO 7/9: Solicitando permisos de notificación al usuario...", true);
      await requestPermissions();

      // Reafirmar delegado en iOS por si algún diálogo alteró el centro de notificaciones
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        try {
          await _iosNotificationChannel.invokeMethod('restoreNotificationDelegate');
        } catch (_) {}

        _logStep("PASO 8/9 [iOS]: Esperando entrega del Token nativo APNs de Apple...", true);
        final apnsToken = await _waitForApnsToken();
        if (apnsToken == null) {
          _logStep(
            "PASO 8/9 [iOS]: ⚠️ Apple aún no entregó el Token APNs. Se pospone getToken() hasta onTokenRefresh.",
            false,
          );
          return;
        }

        await _refreshIosTokenIfEnvironmentChanged();
      }

      _logStep("PASO 9/9: Solicitando FCM Token a Firebase...", true);
      final token = await _initFcmToken();

      if (token != null) {
        await subscribeToTopic('todos');
      }

      _logStep("🎉 COMPLETO: Flujo de inicialización de NotificationService finalizado.", true);
    } catch (e) {
      _logStep("❌ Error en configuración asíncrona de tokens FCM: $e", false);
    }
  }

  /// Espera con reintentos reales a que iOS entregue el APNs token a FirebaseMessaging.
  Future<String?> _waitForApnsToken({
    int maxAttempts = 12,
    Duration interval = const Duration(seconds: 1),
  }) async {
    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        final apnsToken = await _messaging.getAPNSToken();
        if (apnsToken != null && apnsToken.isNotEmpty) {
          _logStep(
            "PASO 8/9 [iOS]: Token APNs obtenido en intento $attempt/$maxAttempts: $apnsToken",
            true,
          );
          return apnsToken;
        }
      } catch (e) {
        _logStep("PASO 8/9 [iOS]: Error consultando APNs (intento $attempt): $e", false);
      }
      await Future.delayed(interval);
    }
    return null;
  }

  /// Limpia una única vez el token FCM del Keychain cuando la app cambia entre Sandbox (Debug) y Producción (TestFlight/App Store).
  Future<void> _refreshIosTokenIfEnvironmentChanged() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      const currentEnv = kReleaseMode ? 'prod' : 'sandbox';
      final savedEnv = prefs.getString(_iosApnsEnvPrefsKey);

      if (savedEnv != currentEnv) {
        _logStep(
          "PASO 8.5/9 [iOS]: Limpiando token FCM previo en Keychain para enlazar entorno '$currentEnv'...",
          true,
        );
        await _messaging.deleteToken();
        await Future.delayed(const Duration(milliseconds: 300));
        await prefs.setString(_iosApnsEnvPrefsKey, currentEnv);
      }
    } catch (e) {
      _logStep("Aviso limpiando caché previa de FCM Token en iOS: $e", false);
    }
  }

  /// Solicitar permisos de notificación al usuario.
  Future<NotificationSettings> requestPermissions() async {
    final settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );

    final androidPlugin = _localNotifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null) {
      try {
        await androidPlugin.requestNotificationsPermission();
      } catch (_) {}
      try {
        await androidPlugin.requestExactAlarmsPermission();
      } catch (_) {}
    }

    _logStep(
      "Estado del permiso de notificaciones: ${settings.authorizationStatus}",
      settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional,
    );
    return settings;
  }

  /// Obtener el Token FCM actual.
  Future<String?> _initFcmToken() async {
    try {
      final token = await _messaging
          .getToken()
          .timeout(const Duration(seconds: 10), onTimeout: () => null);
      if (token != null) {
        _logStep("FCM Token obtenido exitosamente: $token", true);
      } else {
        _logStep("FCM Token retornado nulo o expiró el tiempo de espera.", false);
      }

      return token;
    } catch (e) {
      _logStep("Error obteniendo FCM Token de Firebase: $e", false);
      return null;
    }
  }

  /// Obtener directamente el FCM Token actual.
  Future<String?> getFcmToken() async {
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final apnsToken = await _waitForApnsToken(maxAttempts: 5);
        if (apnsToken == null) return null;
      }
      return await _messaging.getToken();
    } catch (e) {
      return null;
    }
  }

  /// Suscribirse a un tema (Topic) específico de notificaciones.
  Future<void> subscribeToTopic(String topic) async {
    try {
      await _messaging.subscribeToTopic(topic);
      _logStep("Suscrito exitosamente al tema: $topic", true);
    } catch (e) {
      _logStep("Error al suscribirse al tema $topic: $e", false);
    }
  }

  /// Desuscribirse de un tema (Topic) de notificaciones.
  Future<void> unsubscribeFromTopic(String topic) async {
    try {
      await _messaging.unsubscribeFromTopic(topic);
      if (kDebugMode) {
        _logStep("Desuscrito del tema: $topic", true);
      }
    } catch (e) {
      if (kDebugMode) {
        _logStep("Error al desuscribirse del tema $topic: $e", false);
      }
    }
  }

  /// Muestra una notificación personalizada con imagen (o fallback al logo) y diseño seguro.
  Future<void> showNotificationFromRemoteMessage(RemoteMessage message) async {
    final data = message.data;
    
    // Extraer título, cuerpo e imagen del payload
    final String title = data['title'] ?? message.notification?.title ?? 'BullyApp • Alerta';
    final String body = data['body'] ?? message.notification?.body ?? '';
    final String? imageUrl = data['imagen_url'] as String?;

    ByteArrayAndroidBitmap? downloadedBitmap;

    // Intentar descargar la imagen del perro si viene en "imagen_url"
    if (imageUrl != null && imageUrl.trim().isNotEmpty) {
      try {
        final response = await Dio().get<List<int>>(
          imageUrl.trim(),
          options: Options(
            responseType: ResponseType.bytes,
            receiveTimeout: const Duration(seconds: 5),
          ),
        );
        if (response.statusCode == 200 && response.data != null) {
          downloadedBitmap = ByteArrayAndroidBitmap(Uint8List.fromList(response.data!));
        }
      } catch (e) {
        if (kDebugMode) {
          print("⚠️ No se pudo descargar la imagen de la notificación ($imageUrl): $e. Usando diseño con logo.");
        }
      }
    }

    // Configuración segura de estilos en Android según si hay imagen descargada o no
    AndroidNotificationDetails androidDetails;

    if (downloadedBitmap != null) {
      // Estilo con imagen grande cuando se descarga la foto correctamente
      androidDetails = AndroidNotificationDetails(
        _channel.id,
        _channel.name,
        channelDescription: _channel.description,
        importance: Importance.max,
        priority: Priority.high,
        icon: '@mipmap/launcher_icon',
        styleInformation: BigPictureStyleInformation(
          downloadedBitmap,
          contentTitle: title,
          summaryText: body,
        ),
      );
    } else {
      // Estilo de texto expansible ultra-seguro con logo de la app cuando no hay foto
      androidDetails = AndroidNotificationDetails(
        _channel.id,
        _channel.name,
        channelDescription: _channel.description,
        importance: Importance.max,
        priority: Priority.high,
        icon: '@mipmap/launcher_icon',
        largeIcon: const DrawableResourceAndroidBitmap('@mipmap/launcher_icon'),
        styleInformation: BigTextStyleInformation(
          body,
          contentTitle: title,
        ),
      );
    }

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: const DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );

    await _localNotifications.show(
      message.hashCode,
      title,
      body,
      notificationDetails,
      payload: jsonEncode(message.data),
    );
  }

  /// Manejo centralizado al tocar notificaciones.
  void _handleNotificationClick(RemoteMessage message) {
    _processPayloadData(message.data);
  }

  /// Extrae la información del payload (APNs nativo, FCM o local) y genera el evento de navegación sin duplicados.
  void _processPayloadData(Map<String, dynamic> data) {
    if (kDebugMode) {
      print("🔔 PROCESANDO NAVEGACIÓN O ACCIÓN POR NOTIFICACIÓN");
      print("Payload data: $data");
    }

    final Map<String, dynamic> normalized = Map<String, dynamic>.from(data);

    // Si proviene de flutter_local_notifications en iOS, `payload` viene como JSON String dentro de userInfo
    final dynamic nestedPayload = normalized['payload'];
    if (nestedPayload is String && nestedPayload.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(nestedPayload);
        if (decoded is Map) {
          normalized.addAll(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    } else if (nestedPayload is Map) {
      normalized.addAll(Map<String, dynamic>.from(nestedPayload));
    }

    // Si viene anidado bajo `data`
    final dynamic nestedData = normalized['data'];
    if (nestedData is String && nestedData.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(nestedData);
        if (decoded is Map) {
          normalized.addAll(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    } else if (nestedData is Map) {
      normalized.addAll(Map<String, dynamic>.from(nestedData));
    }

    String? targetUrl;
    final dynamic animalId = normalized['animal_id'] ??
        normalized['animalId'] ??
        normalized['id'] ??
        normalized['dog_id'] ??
        normalized['dogId'] ??
        normalized['bully_id'];

    if (animalId != null && animalId.toString().trim().isNotEmpty) {
      final String idStr = animalId.toString().trim();
      targetUrl = 'https://bullyapp.com.pe/bullys/$idStr';
    } else {
      final dynamic directUrl =
          normalized['url'] ?? normalized['link'] ?? normalized['target_url'];
      if (directUrl is String &&
          directUrl.trim().startsWith('https://bullyapp.com.pe')) {
        targetUrl = directUrl.trim();
      }
    }

    if (targetUrl == null || targetUrl.isEmpty) return;

    final DateTime now = DateTime.now();
    if (_lastDispatchedUrl == targetUrl &&
        _lastDispatchedAt != null &&
        now.difference(_lastDispatchedAt!) < const Duration(seconds: 2)) {
      pendingTargetUrl ??= targetUrl;
      markNotificationNavigation();
      return;
    }

    _lastDispatchedUrl = targetUrl;
    _lastDispatchedAt = now;
    pendingTargetUrl = targetUrl;
    markNotificationNavigation();

    _logStep("🔗 Redirección por notificación generada: $targetUrl", true);
    selectNotificationStream.add(targetUrl);
  }

  /// Consulta si la vacuna de un perro específico ya fue agendada previamente en este dispositivo.
  Future<bool> isVaccineReminderScheduled(int dogId, {String? vaccineDateStr}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String? savedDate = prefs.getString('scheduled_vaccine_date_$dogId');
      if (savedDate == null) return false;
      if (vaccineDateStr != null) {
        return savedDate == vaccineDateStr;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Cancela la vacuna agendada previamente para un perro específico.
  Future<void> cancelVaccineReminder(int dogId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('scheduled_vaccine_date_$dogId');
      _scheduledDogIds.remove(dogId.hashCode);

      if (defaultTargetPlatform == TargetPlatform.android) {
        await Workmanager().cancelByUniqueName("vaccine_task_$dogId");
      }
      await _localNotifications.cancel(dogId.hashCode);
      if (kDebugMode) {
        print("🗑️ Recordatorio de vacuna cancelado para dogId: $dogId");
      }
    } catch (e) {
      if (kDebugMode) {
        print("Error al cancelar recordatorio de vacuna: $e");
      }
    }
  }

  /// Programa un recordatorio local de vacuna para un perro específico.
  Future<void> scheduleVaccineReminder({
    required int dogId,
    required String dogName,
    required String vaccineDateStr,
    bool isFallback = false,
  }) async {
    try {
      // Verificar si ya fue programado en SharedPreferences para esta misma fecha
      final prefs = await SharedPreferences.getInstance();
      final String prefKey = 'scheduled_vaccine_date_$dogId';
      final String? previousScheduledDate = prefs.getString(prefKey);

      if (!isFallback && previousScheduledDate == vaccineDateStr) {
        if (kDebugMode) {
          print("ℹ️ Recordatorio de vacuna ya agendado previamente para $dogName en la fecha $vaccineDateStr (ID: $dogId). Omitiendo duplicado.");
        }
        return;
      }

      tz.Location location;
      try {
        location = tz.getLocation('America/Lima');
      } catch (_) {
        location = tz.local;
      }

      DateTime scheduledTime;
      tz.TZDateTime tzScheduledTime;
      final Duration testDuration = const Duration(days: 7); // 1 semana (7 días)

      if (isFallback) {
        if (kDebugMode) {
          print("⚠️ SIN FECHA DE VACUNA. REGISTRANDO 1 semana (7 días) hacia adelante para $dogName (ID: $dogId)");
        }
        final tzNow = tz.TZDateTime.now(location);
        tzScheduledTime = tzNow.add(testDuration);
        scheduledTime = DateTime.fromMillisecondsSinceEpoch(tzScheduledTime.millisecondsSinceEpoch);
      } else {
        DateTime? vaccineDate = DateTime.tryParse(vaccineDateStr);
        if (vaccineDate == null) return;

        scheduledTime = DateTime(
          vaccineDate.year,
          vaccineDate.month,
          vaccineDate.day,
          9,
          0,
        );
        tzScheduledTime = tz.TZDateTime(
          location,
          scheduledTime.year,
          scheduledTime.month,
          scheduledTime.day,
          scheduledTime.hour,
          scheduledTime.minute,
          scheduledTime.second,
        );
      }

      if (tzScheduledTime.isBefore(tz.TZDateTime.now(location))) return;

      const notificationDetails = NotificationDetails(
        android: AndroidNotificationDetails(
          'high_importance_channel',
          'Notificaciones Importantes',
          channelDescription: 'Canal principal para notificaciones de Bully App',
          importance: Importance.max,
          priority: Priority.high,
          icon: '@mipmap/launcher_icon',
          playSound: true,
          enableVibration: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      );

      final int notificationId = dogId.hashCode;

      // Evitar reprogramar o reiniciar el temporizador de la alarma si ya se agendó en esta sesión
      if (_scheduledDogIds.contains(notificationId)) {
        if (kDebugMode) {
          print("ℹ️ Recordatorio de vacuna ya agendado previamente para $dogName (ID: $dogId). Omitiendo reprogramación.");
        }
        return;
      }
      _scheduledDogIds.add(notificationId);
      await prefs.setString(prefKey, vaccineDateStr);

      // Solicitar permiso de alarmas exactas en Android si está disponible
      final androidPlugin = _localNotifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidPlugin != null) {
        try {
          await androidPlugin.requestExactAlarmsPermission();
        } catch (_) {}
      }

      final String payloadStr = jsonEncode({'animal_id': dogId});

      // Si estamos en modo prueba, enviamos un aviso instantáneo y activamos un Timer en memoria de respaldo
      if (isFallback) {
        await _localNotifications.show(
          99999,
          '🧪 Recordatorio para $dogName',
          'Se agendó la vacuna de $dogName para dentro de 1 semana (7 días).',
          notificationDetails,
          payload: payloadStr,
        );

        // Timer de respaldo en memoria si la app sigue activa/minimizada
        Timer(testDuration, () async {
          try {
            await _localNotifications.show(
              notificationId + 1,
              '💉 Recordatorio de Vacuna: $dogName',
              'Es momento de revisar o aplicar la próxima vacuna de $dogName.',
              notificationDetails,
              payload: payloadStr,
            );
          } catch (_) {}
        });
      }

      // Programación en Android mediante WorkManager para sobrevivir al cierre completo de la app
      if (defaultTargetPlatform == TargetPlatform.android) {
        final Duration delay = tzScheduledTime.difference(tz.TZDateTime.now(location));
        final Duration initialDelay = delay.isNegative ? Duration.zero : delay;

        try {
          await Workmanager().registerOneOffTask(
            "vaccine_task_$dogId",
            vaccineReminderTaskKey,
            initialDelay: initialDelay,
            inputData: {
              'dogId': dogId,
              'dogName': dogName,
            },
            existingWorkPolicy: isFallback ? ExistingWorkPolicy.replace : ExistingWorkPolicy.keep,
            constraints: Constraints(
              networkType: NetworkType.notRequired,
              requiresBatteryNotLow: false,
              requiresCharging: false,
              requiresDeviceIdle: false,
            ),
          );

          if (kDebugMode) {
            print("⚙️ [WORKMANAGER] Tarea agendada en Android con retraso de ${initialDelay.inSeconds}s (ID: $dogId)");
          }
        } catch (e) {
          if (kDebugMode) {
            print("⚠️ Error registrando tarea en WorkManager: $e");
          }
        }
      }

      try {
        await _localNotifications.zonedSchedule(
          notificationId,
          '💉 Recordatorio de Vacuna: $dogName',
          'Es momento de revisar o aplicar la próxima vacuna de $dogName.',
          tzScheduledTime,
          notificationDetails,
          payload: payloadStr,
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
        );
      } catch (e) {
        if (kDebugMode) {
          print("⚠️ Reintentando zonedSchedule en modo alarmClock debido a: $e");
        }
        try {
          await _localNotifications.zonedSchedule(
            notificationId,
            '💉 Recordatorio de Vacuna: $dogName',
            'Es momento de revisar o aplicar la próxima vacuna de $dogName.',
            tzScheduledTime,
            notificationDetails,
            payload: payloadStr,
            androidScheduleMode: AndroidScheduleMode.alarmClock,
            uiLocalNotificationDateInterpretation:
                UILocalNotificationDateInterpretation.absoluteTime,
          );
        } catch (e2) {
          if (kDebugMode) {
            print("⚠️ Reintentando zonedSchedule en modo inexacto debido a: $e2");
          }
          await _localNotifications.zonedSchedule(
            notificationId,
            '💉 Recordatorio de Vacuna: $dogName',
            'Es momento de revisar o aplicar la próxima vacuna de $dogName.',
            tzScheduledTime,
            notificationDetails,
            payload: payloadStr,
            androidScheduleMode: AndroidScheduleMode.inexact,
            uiLocalNotificationDateInterpretation:
                UILocalNotificationDateInterpretation.absoluteTime,
          );
        }
      }

      if (kDebugMode) {
        final formattedTime =
            "${scheduledTime.hour.toString().padLeft(2, '0')}:${scheduledTime.minute.toString().padLeft(2, '0')}";
        print(
          "💉 Recordatorio de vacuna registrado para $dogName el ${scheduledTime.day}/${scheduledTime.month}/${scheduledTime.year} a las $formattedTime (ID: $dogId)",
        );
      }
    } catch (e) {
      if (kDebugMode) {
        print("Error programando recordatorio de vacuna: $e");
      }
    }
  }
}
