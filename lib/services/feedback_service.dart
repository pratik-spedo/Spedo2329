import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

class FeedbackService {
  static const String _recipient = 'lathiyapratik2329@gmail.com';
  static final Uri _endpoint = Uri.https('formsubmit.co', '/ajax/$_recipient');

  Future<void> sendFeedback({
    required String name,
    required String email,
    required int rating,
    required String category,
    required String message,
    String? deviceInfo,
  }) async {
    final subject = '[Spedo AI Feedback] $category - $rating/5 Stars';
    final body = <String, String>{
      '_subject': subject,
      '_template': 'table',
      '_captcha': 'false',
      'name': name.trim().isEmpty ? 'Spedo User' : name.trim(),
      'email': email.trim().isEmpty ? 'not-provided@spedo.ai' : email.trim(),
      'rating': '$rating/5',
      'category': category,
      'message': message.trim(),
      if (deviceInfo != null && deviceInfo.trim().isNotEmpty)
        'device_info': deviceInfo.trim(),
    };

    try {
      final response = await http
          .post(
            _endpoint,
            headers: const {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Origin': 'https://spedo2329.netlify.app',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode != 200 && response.statusCode != 201) {
        throw FeedbackDeliveryException(
          'The feedback service returned ${response.statusCode}.',
        );
      }
    } on TimeoutException {
      throw const FeedbackDeliveryException(
        'The request timed out. Check your connection and try again.',
      );
    } on FeedbackDeliveryException {
      rethrow;
    } catch (error) {
      debugPrint('Feedback delivery failed: $error');
      throw const FeedbackDeliveryException(
        'Could not send feedback. Check your connection and try again.',
      );
    }
  }

  Future<bool> launchMailtoFallback({
    required String name,
    required String email,
    required int rating,
    required String category,
    required String message,
    String? deviceInfo,
  }) async {
    final subject = '[Spedo AI Feedback] $category - $rating/5 Stars';
    final details = <String>[
      'Name: ${name.trim().isEmpty ? 'Spedo User' : name.trim()}',
      'Email: ${email.trim().isEmpty ? 'not-provided@spedo.ai' : email.trim()}',
      'Rating: $rating/5',
      'Category: $category',
      if (deviceInfo != null && deviceInfo.trim().isNotEmpty)
        'Device info: ${deviceInfo.trim()}',
      '',
      message.trim(),
    ].join('\n');
    final uri = Uri(
      scheme: 'mailto',
      path: _recipient,
      queryParameters: {'subject': subject, 'body': details},
    );
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (error) {
      debugPrint('Could not open the email app for feedback: $error');
      return false;
    }
  }
}

class FeedbackDeliveryException implements Exception {
  final String message;
  const FeedbackDeliveryException(this.message);

  @override
  String toString() => message;
}
