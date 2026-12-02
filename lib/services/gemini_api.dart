import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

class AiFailure implements Exception {
  const AiFailure(this.message);
  final String message;
}

class AiModel {
  const AiModel(this.id, this.label);
  final String id, label;
  Map<String, String> toJson() => {'id': id, 'label': label};
  static bool validId(String id) =>
      RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,119}$').hasMatch(id);
}

/// Uses the current Gemini REST contract without a hardcoded model catalog.
class GeminiApi {
  GeminiApi([Dio? dio])
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 45),
            ),
          );
  final Dio _dio;
  void close() => _dio.close();
  static const _base = 'https://generativelanguage.googleapis.com/v1beta';

  Options _options(String key) => Options(headers: {'x-goog-api-key': key});

  Future<List<AiModel>> listModels(String key) async {
    if (key.trim().isEmpty) throw const AiFailure('API 키를 입력해 주세요.');
    final found = <String, AiModel>{};
    final seen = <String>{};
    String? token;
    try {
      for (var page = 0; page < 20; page++) {
        final response = await _dio.get<Map<String, dynamic>>(
          '$_base/models',
          queryParameters: {
            'pageSize': 100,
            if (token != null) 'pageToken': token,
          },
          options: _options(key.trim()),
        );
        final data = response.data!;
        for (final row in data['models'] as List? ?? []) {
          final name = row['name']?.toString() ?? '';
          final id = name.startsWith('models/') ? name.substring(7) : name;
          final lower = id.toLowerCase();
          final methods = row['supportedGenerationMethods'] as List? ?? [];
          if (!AiModel.validId(id) ||
              !methods.contains('generateContent') ||
              [
                'embedding',
                'image',
                'tts',
                'audio',
                'robotics',
              ].any(lower.contains)) {
            continue;
          }
          found[id] = AiModel(id, row['displayName']?.toString() ?? id);
        }
        token = data['nextPageToken'] as String?;
        if (token == null || token.isEmpty) {
          if (found.isEmpty) {
            throw const AiFailure(
              '이 키로 조회된 텍스트 생성 모델이 없습니다. 모델 ID 직접 입력 또는 계정 권한을 확인하세요.',
            );
          }
          return found.values.toList()
            ..sort((a, b) => a.label.compareTo(b.label));
        }
        if (!seen.add(token)) break;
      }
      throw const AiFailure('모델 목록 전체를 가져오지 못했습니다. 다시 시도해 주세요.');
    } on AiFailure {
      rethrow;
    } on DioException catch (e) {
      throw _requestFailure(e, '모델 목록 조회');
    } catch (_) {
      throw failure(null);
    }
  }

  Future<String> generate(
    String key,
    String model,
    String prompt, {
    bool connectionTest = false,
    void Function(String)? onProgress,
  }) async {
    if (!AiModel.validId(model)) {
      throw const AiFailure('사용할 모델을 선택하거나 모델 ID를 입력해 주세요.');
    }
    final body = {
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': prompt},
          ],
        },
      ],
      'generationConfig': {'maxOutputTokens': connectionTest ? 256 : 8192},
    };
    if (onProgress != null && !connectionTest) {
      return _streamBriefing(key, model, body, onProgress);
    }
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$_base/models/$model:generateContent',
        options: _options(key),
        data: body,
      );
      final candidates = response.data?['candidates'] as List? ?? [];
      if (candidates.isEmpty) {
        throw const AiFailure('모델이 응답을 생성하지 않았습니다. 안전 필터 또는 모델 지원 여부를 확인하세요.');
      }
      final parts = candidates.first['content']?['parts'] as List? ?? [];
      final text = parts
          .where((p) => p['thought'] != true && p['text'] is String)
          .map((p) => p['text'] as String)
          .join('\n')
          .trim();
      if (text.isEmpty) {
        throw const AiFailure('텍스트 응답이 없습니다. 텍스트 생성 모델을 선택하거나 다시 시도해 주세요.');
      }
      return text;
    } on AiFailure {
      rethrow;
    } on DioException catch (e) {
      throw _requestFailure(e, connectionTest ? '연결 테스트' : '응답 생성');
    } catch (_) {
      throw failure(null);
    }
  }

  Future<String> _streamBriefing(
    String key,
    String model,
    Map<String, Object> body,
    void Function(String) onProgress,
  ) async {
    final cancel = CancelToken();
    final deadline = Timer(const Duration(seconds: 65), cancel.cancel);
    final text = StringBuffer();
    var completed = false;
    try {
      final response = await _dio.post<ResponseBody>(
        '$_base/models/$model:streamGenerateContent',
        queryParameters: {'alt': 'sse'},
        options: _options(key)..responseType = ResponseType.stream,
        data: body,
        cancelToken: cancel,
      );
      final lines = const LineSplitter().bind(
        utf8.decoder.bind(response.data!.stream),
      );
      final eventData = <String>[];
      await for (final line in lines.timeout(const Duration(seconds: 45))) {
        if (line.startsWith('data:')) {
          eventData.add(line.substring(5).trimLeft());
          continue;
        }
        if (line.isNotEmpty || eventData.isEmpty) continue;
        final data = eventData.join('\n');
        eventData.clear();
        if (data == '[DONE]') break;
        final event = jsonDecode(data) as Map<String, dynamic>;
        if (event.containsKey('error')) {
          throw const AiFailure('Google이 요약 생성 중 오류를 반환했습니다.');
        }
        final candidates = event['candidates'] as List? ?? [];
        if (candidates.isEmpty) continue;
        final candidate = candidates.first as Map;
        final parts = candidate['content']?['parts'] as List? ?? [];
        final previousLength = text.length;
        for (final part in parts) {
          if (part is Map &&
              part['thought'] != true &&
              part['text'] is String) {
            text.write(part['text']);
          }
        }
        if (text.length != previousLength) onProgress(text.toString());
        final reason = candidate['finishReason'];
        if (reason == 'STOP') {
          completed = true;
          break;
        }
        if (reason != null && reason != 'FINISH_REASON_UNSPECIFIED') {
          throw const AiFailure('Google이 요약 생성을 완료하지 못했습니다.');
        }
      }
      if (!completed || text.toString().trim().isEmpty) {
        throw const AiFailure('요약 스트림에서 완성된 답변을 받지 못했습니다.');
      }
      return text.toString().trim();
    } on AiFailure {
      rethrow;
    } on TimeoutException {
      throw const AiFailure('AI 요약의 다음 응답을 기다리는 시간이 초과됐습니다.');
    } on DioException catch (error) {
      if (cancel.isCancelled) {
        throw const AiFailure('AI 요약 전체 요청 시간이 초과됐습니다 (65초).');
      }
      throw _requestFailure(error, '요약 스트리밍');
    } catch (_) {
      throw const AiFailure('요약 스트림을 읽는 중 오류가 발생했습니다.');
    } finally {
      deadline.cancel();
      cancel.cancel();
    }
  }

  static AiFailure _requestFailure(DioException error, String operation) {
    final response = error.response;
    final code = response?.statusCode;
    final payload = response?.data;
    final details = payload is Map ? payload['error'] : null;
    final status = details is Map ? details['status'] : null;
    const knownStatuses = {
      'INVALID_ARGUMENT',
      'FAILED_PRECONDITION',
      'UNAUTHENTICATED',
      'PERMISSION_DENIED',
      'NOT_FOUND',
      'RESOURCE_EXHAUSTED',
      'INTERNAL',
      'UNAVAILABLE',
      'DEADLINE_EXCEEDED',
    };
    const knownReasons = {
      'API_KEY_INVALID',
      'API_KEY_SERVICE_BLOCKED',
      'API_KEY_HTTP_REFERRER_BLOCKED',
      'API_KEY_ANDROID_APP_BLOCKED',
      'SERVICE_DISABLED',
      'BILLING_DISABLED',
      'RATE_LIMIT_EXCEEDED',
    };
    final entries = details is Map ? details['details'] : null;
    final reasons = <String>{
      if (entries is List)
        for (final entry in entries)
          if (entry is Map && knownReasons.contains(entry['reason']))
            entry['reason'] as String,
    };
    final diagnostic = [
      operation,
      if (code != null) 'HTTP $code' else 'HTTP 응답 없음',
      if (knownStatuses.contains(status)) status as String,
      ...reasons,
    ].join(' · ');
    final guidance = switch (error.type) {
      DioExceptionType.connectionTimeout => 'Google 서버에 연결하는 시간이 초과됐습니다.',
      DioExceptionType.sendTimeout => 'Google 서버로 요청을 보내는 시간이 초과됐습니다.',
      DioExceptionType.receiveTimeout => 'Google 서버의 응답을 기다리는 시간이 초과됐습니다.',
      DioExceptionType.connectionError => 'Google 서버와 연결하지 못했거나 연결이 끊겼습니다.',
      DioExceptionType.badCertificate => 'Google 서버와의 보안 연결을 확인하지 못했습니다.',
      DioExceptionType.unknown when code == null =>
        'Google 요청 처리 중 통신 오류가 발생했습니다. HTTP 상태 코드를 받지 못했습니다.',
      _ => failure(code).message,
    };
    return AiFailure('$guidance\n$diagnostic');
  }

  static AiFailure failure(int? status) => AiFailure(switch (status) {
    400 => '요청을 처리하지 못했습니다. API 키와 선택 모델의 지원 여부를 확인하세요.',
    401 || 403 => 'API 키의 인증·지역·모델 접근 권한을 확인하세요.',
    404 => '해당 모델을 사용할 수 없습니다. 사용 가능 모델 목록을 새로 불러와 선택하세요.',
    429 => 'Google API 할당량 또는 사용 한도에 도달했습니다. 계정의 요금·할당량을 확인하세요.',
    500 ||
    502 ||
    503 ||
    504 => 'Google AI 서비스가 일시적으로 응답하지 않습니다. 잠시 후 다시 시도하세요.',
    _ => 'Google AI 요청에 실패했습니다. 네트워크와 API 키를 확인하세요.',
  });
}
