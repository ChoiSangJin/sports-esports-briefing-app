import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sports_esports_briefing/services/gemini_api.dart';
import 'package:sports_esports_briefing/services/ai_summary_service.dart';
import 'package:sports_esports_briefing/services/api_key_storage_service.dart';
import 'support/http_fixture.dart';

void main() {
  test(
    'SSE exposes partial text before completion and preserves split UTF-8',
    () async {
      final stream = StreamController<Uint8List>();
      addTearDown(() {
        unawaited(stream.close());
      });
      final first = Completer<String>();
      final dio = Dio()
        ..httpClientAdapter = HttpFixture((options) {
          expect(
            options.uri.path,
            '/v1beta/models/gemini-test:streamGenerateContent',
          );
          expect(options.queryParameters['alt'], 'sse');
          return ResponseBody(stream.stream, 200);
        });
      addTearDown(dio.close);
      final result = GeminiApi(dio).generate(
        'fixture-key',
        'gemini-test',
        'report',
        onProgress: (text) {
          if (!first.isCompleted) first.complete(text);
        },
      );
      final bytes = utf8.encode(
        'data: {"candidates":[{"content":{"parts":[{"thought":true,"text":"hidden"},{"text":"한"}]}}]}\r\n\r\n',
      );
      final split = bytes.indexOf(utf8.encode('한').first) + 1;
      stream.add(Uint8List.fromList(bytes.take(split).toList()));
      stream.add(Uint8List.fromList(bytes.skip(split).toList()));
      expect(await first.future, '한');
      stream.add(
        Uint8List.fromList(
          utf8.encode(
            'data: {"candidates":[{"content":{"parts":[{"text":"글"}]},"finishReason":"STOP"}]}\n\n',
          ),
        ),
      );
      expect(await result, '한글');
    },
  );

  test(
    'model discovery follows pagination, accepts newer models and excludes non-text models',
    () async {
      var calls = 0;
      final dio = Dio()
        ..httpClientAdapter = HttpFixture((options) {
          calls++;
          expect(options.headers['x-goog-api-key'], 'fixture-key');
          expect(options.uri.toString(), isNot(contains('fixture-key')));
          if (calls == 1) {
            return jsonResponse({
              'models': [
                {
                  'name': 'models/gemini-3.8-flash',
                  'displayName': 'Gemini 3.8 Flash',
                  'supportedGenerationMethods': ['generateContent'],
                },
                {
                  'name': 'models/gemini-3.8-flash-tts',
                  'supportedGenerationMethods': ['generateContent'],
                },
                {
                  'name': 'models/gemini-image',
                  'supportedGenerationMethods': ['generateContent'],
                },
                {
                  'name': 'models/text-embedding',
                  'supportedGenerationMethods': ['embedContent'],
                },
                {
                  'name': 'models/../../bad',
                  'supportedGenerationMethods': ['generateContent'],
                },
              ],
              'nextPageToken': 'next',
            });
          }
          expect(options.queryParameters['pageToken'], 'next');
          return jsonResponse({
            'models': [
              {
                'name': 'models/gemini-4-argon',
                'displayName': 'Gemini 4 Argon',
                'supportedGenerationMethods': ['generateContent'],
              },
            ],
          });
        });
      final models = await GeminiApi(dio).listModels(' fixture-key ');
      expect(models.map((m) => m.id), ['gemini-3.8-flash', 'gemini-4-argon']);
      expect(calls, 2);
    },
  );

  test(
    'generateContent uses selected model, no legacy whitelist, and returns visible text only',
    () async {
      final dio = Dio()
        ..httpClientAdapter = HttpFixture((options) {
          expect(options.method, 'POST');
          expect(
            options.uri.path,
            '/v1beta/models/gemini-new-release:generateContent',
          );
          expect(
            (options.data as Map)['contents'][0]['parts'][0]['text'],
            'report',
          );
          return jsonResponse({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': 'private reasoning', 'thought': true},
                    {'text': '한국어 요약'},
                    {'text': '통계 분석'},
                  ],
                },
              },
            ],
          });
        });
      expect(
        await GeminiApi(
          dio,
        ).generate('fixture-key', 'gemini-new-release', 'report'),
        '한국어 요약\n통계 분석',
      );
    },
  );

  test(
    'connection test bounds generation and distinguishes transport errors',
    () async {
      for (final (type, message) in [
        (DioExceptionType.connectionError, '연결하지 못했거나 연결이 끊겼습니다'),
        (DioExceptionType.receiveTimeout, '응답을 기다리는 시간이 초과됐습니다'),
      ]) {
        final dio = Dio();
        addTearDown(dio.close);
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              expect(
                (options.data as Map)['generationConfig']['maxOutputTokens'],
                256,
              );
              handler.reject(DioException(requestOptions: options, type: type));
            },
          ),
        );
        await expectLater(
          GeminiApi(dio).generate(
            'fixture-key',
            'gemini-test',
            'Reply with OK only.',
            connectionTest: true,
          ),
          throwsA(
            isA<AiFailure>().having(
              (error) => error.message,
              'diagnostic',
              allOf(contains(message), contains('연결 테스트 · HTTP 응답 없음')),
            ),
          ),
        );
      }
    },
  );

  test(
    'quota and unavailable model errors are actionable and never disclose provider payload',
    () async {
      for (final status in [429, 404, 403]) {
        final dio = Dio()
          ..httpClientAdapter = HttpFixture(
            (_) => jsonResponse({
              'error': {
                'message': 'DO-NOT-LEAK fixture-key',
                'status': 'NOT_FOUND',
                'details': [
                  {'reason': 'SERVICE_DISABLED'},
                  {'reason': 'DO-NOT-LEAK'},
                ],
              },
            }, status: status),
          );
        await expectLater(
          GeminiApi(dio).generate('fixture-key', 'gemini-test', 'test'),
          throwsA(
            isA<AiFailure>().having(
              (e) => e.message,
              'safe message',
              allOf(
                isNot(contains('DO-NOT-LEAK')),
                isNot(contains('fixture-key')),
                contains('응답 생성 · HTTP $status'),
                contains('NOT_FOUND'),
                contains('SERVICE_DISABLED'),
                contains(switch (status) {
                  429 => '할당량',
                  404 => '모델',
                  _ => '권한',
                }),
              ),
            ),
          ),
        );
      }
    },
  );

  test(
    'repeated pagination is an error and cannot cache a misleading partial catalog',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final dio = Dio()
        ..httpClientAdapter = HttpFixture(
          (_) => jsonResponse({'models': [], 'nextPageToken': 'same'}),
        );
      final service = AiSummaryService(
        preferences,
        ApiKeyStorageService(),
        api: GeminiApi(dio),
      );
      await expectLater(
        service.discoverModels('fixture-key'),
        throwsA(isA<AiFailure>()),
      );
      expect(preferences.getString('ai_models'), isNull);
    },
  );

  test(
    'successful model catalog persists without key and survives service restart',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final dio = Dio()
        ..httpClientAdapter = HttpFixture(
          (_) => jsonResponse({
            'models': [
              {
                'name': 'models/gemini-future',
                'supportedGenerationMethods': ['generateContent'],
              },
            ],
          }),
        );
      final service = AiSummaryService(
        preferences,
        ApiKeyStorageService(),
        api: GeminiApi(dio),
      );
      await service.discoverModels('fixture-key');
      expect(
        preferences.getString('ai_models'),
        isNot(contains('fixture-key')),
      );
      expect(jsonDecode(preferences.getString('ai_models')!), hasLength(1));
      final next = AiSummaryService(preferences, ApiKeyStorageService());
      expect(next.availableModels.single.id, 'gemini-future');
      await next.setModel('gemini-future');
      expect(next.model, 'gemini-future');
    },
  );
}
