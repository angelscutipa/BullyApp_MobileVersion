// lib/features/auth/data/datasources/auth_remote_data_source.dart

import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bully_app/core/global_variables.dart';
import 'package:bully_app/core/storage/auth_local_data_source.dart';
import 'package:bully_app/features/auth/data/models/login_response_model.dart';

class AuthRemoteDataSource {
  final Dio _dio;
  final String _baseUrl = apiBaseUrl; // URL base de la API

  AuthRemoteDataSource({Dio? dio}) : _dio = dio ?? Dio();

  /// Inicia sesión con correo y contraseña, y persiste token y usuario localmente.
  Future<LoginResponseModel?> login({
    required String email,
    required String password,
  }) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/mobile/login',
        data: {
          'email': email,
          'password': password,
        },
        options: Options(
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
        ),
      );

      print("JSON LOGIN: " + response.toString());

      if (response.statusCode == 200 && response.data != null) {
        final loginResponse = LoginResponseModel.fromJson(
          response.data as Map<String, dynamic>,
        );

        // Si la autenticación fue exitosa y tenemos token y usuario, los guardamos
        if (loginResponse.token != null && loginResponse.user != null) {
          await _saveSessionData(
            token: loginResponse.token!,
            user: loginResponse.user!,
          );
        }

        return loginResponse;
      }

      return null;
    } on DioException catch (e) {
      print("Error de Dio en AuthRemoteDataSource: ${e.message}");
      if (e.response != null) {
        print("Respuesta de error de la API: ${e.response?.data}");
      }
      return null;
    } catch (e) {
      print("Error inesperado en AuthRemoteDataSource: $e");
      return null;
    }
  }

  /// Inicia sesión en el backend enviando el access_token o id_token obtenido de Google nativo.
  Future<LoginResponseModel?> loginWithGoogle({
    String? accessToken,
    String? idToken,
  }) async {
    try {
      final Map<String, dynamic> payload = {};
      if (accessToken != null && accessToken.isNotEmpty) {
        payload['access_token'] = accessToken;
      } else if (idToken != null && idToken.isNotEmpty) {
        payload['id_token'] = idToken;
      }

      // Obtener cookies actuales del WebView (XSRF-TOKEN y sesión de Laravel)
      final cookieManager = CookieManager.instance();
      final webUri = WebUri("https://bullyapp.com.pe");
      final webCookies = await cookieManager.getCookies(url: webUri);

      final Map<String, String> headers = {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        'Origin': 'https://bullyapp.com.pe',
        'Referer': 'https://bullyapp.com.pe/login',
      };

      if (webCookies.isNotEmpty) {
        headers['Cookie'] =
            webCookies.map((c) => '${c.name}=${c.value}').join('; ');
        for (final c in webCookies) {
          if (c.name == 'XSRF-TOKEN') {
            headers['X-XSRF-TOKEN'] = Uri.decodeComponent(c.value.toString());
            break;
          }
        }
      }

      debugPrint("🚀 Enviando token de Google a $_baseUrl/mobile/auth/google...");
      final response = await _dio.post(
        '$_baseUrl/mobile/auth/google',
        data: payload,
        options: Options(headers: headers),
      );

      debugPrint("✅ JSON LOGIN GOOGLE: ${response.data}");

      // Si el backend devuelve cookies de sesión en Set-Cookie, sincronizarlas con el WebView
      final setCookieHeaders = response.headers['set-cookie'];
      if (setCookieHeaders != null && setCookieHeaders.isNotEmpty) {
        debugPrint("🍪 Set-Cookie recibido de /mobile/auth/google: $setCookieHeaders");
        for (final rawCookie in setCookieHeaders) {
          final firstPart = rawCookie.split(';').first.trim();
          final eqIndex = firstPart.indexOf('=');
          if (eqIndex > 0) {
            final name = firstPart.substring(0, eqIndex).trim();
            final value = firstPart.substring(eqIndex + 1).trim();
            await cookieManager.setCookie(
              url: webUri,
              name: name,
              value: value,
              domain: 'bullyapp.com.pe',
              path: '/',
              isSecure: true,
            );
          }
        }
      }

      if ((response.statusCode == 200 || response.statusCode == 201) &&
          response.data != null) {
        final loginResponse = LoginResponseModel.fromJson(
          response.data as Map<String, dynamic>,
        );

        if (loginResponse.token != null && loginResponse.user != null) {
          await _saveSessionData(
            token: loginResponse.token!,
            user: loginResponse.user!,
          );
        }

        return loginResponse;
      }

      return null;
    } on DioException catch (e) {
      debugPrint("❌ Error de Dio en loginWithGoogle: ${e.message}");
      if (e.response != null) {
        debugPrint("Respuesta de error de la API (/mobile/auth/google): ${e.response?.data}");
      }
      // Si falló con access_token y tenemos id_token, reintentar con id_token
      if (accessToken != null &&
          accessToken.isNotEmpty &&
          idToken != null &&
          idToken.isNotEmpty) {
        debugPrint("🔄 Reintentando /mobile/auth/google usando id_token...");
        return loginWithGoogle(accessToken: null, idToken: idToken);
      }
      return null;
    } catch (e) {
      debugPrint("❌ Error inesperado en loginWithGoogle: $e");
      return null;
    }
  }

  /// Métodos auxiliares para persistencia local con SharedPreferences y SecureStorage

  Future<void> _saveSessionData({
    required String token,
    required Map<String, dynamic> user,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('auth_token', token);
    await prefs.setString('user_data', jsonEncode(user));
    await prefs.setString('cached_user', jsonEncode(user));

    final authLocal = AuthLocalDataSource(
      secureStorage: const FlutterSecureStorage(),
    );
    await authLocal.saveToken(token);
  }

  /// Obtener el token guardado
  Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('auth_token');
  }

  /// Obtener los datos del usuario guardados
  Future<Map<String, dynamic>?> getUser() async {
    final prefs = await SharedPreferences.getInstance();
    final userString = prefs.getString('user_data');
    if (userString != null) {
      return jsonDecode(userString) as Map<String, dynamic>;
    }
    return null;
  }

  /// Cerrar sesión / Limpiar datos guardados
  Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('auth_token');
    await prefs.remove('user_data');
  }
}