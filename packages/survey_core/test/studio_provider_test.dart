import 'dart:convert';
import 'dart:io';
import 'package:survey_core/survey_core.dart';
import 'package:test/test.dart';

void main() {
  for (final kind in AiProviderKind.values) {
    test('$kind sends a tool response with locally calculated distance', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final client = SurveyAiClient(config: AiProviderConfig(kind: kind, baseUrl: 'http://127.0.0.1:${server.port}'));
      final gemini = kind == AiProviderKind.gemini;
      var round = 0;
      server.listen((request) async {
        final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        final first = round++ == 0;
        if (first) {
          expect(jsonEncode(data['tools']), isNot(contains('export_analysis_xlsx')));
          if (gemini) {
            final keys = data['tools'][0]['function_declarations'][0]['parameters']['properties'] as Map;
            expect(keys, contains('ax'));
            expect(keys, isNot(contains('type')));
          }
        } else {
          expect(jsonEncode(data), contains('distance_m'));
          expect(jsonEncode(data), contains('50.0'));
        }
        const args = {'ax': 1000, 'ay': 2000, 'bx': 1030, 'by': 2040};
        final part = first
            ? {
                'functionCall': {'name': 'calc_inverse', 'args': args}
              }
            : {'text': 'OK'};
        final msg = first
            ? {
                'role': 'assistant',
                'tool_calls': [
                  {
                    'id': 'call1',
                    'type': 'function',
                    'function': {'name': 'calc_inverse', 'arguments': jsonEncode(args)}
                  }
                ]
              }
            : {'role': 'assistant', 'content': 'OK'};
        request.response.write(jsonEncode(gemini
            ? {
                'candidates': [
                  {
                    'content': {
                      'parts': [part]
                    }
                  }
                ]
              }
            : {
                'choices': [
                  {'message': msg}
                ]
              }));
        await request.response.close();
      });
      final result = await client.chatWithTools(prompt: 'Inverse');
      expect(result.text, 'OK', reason: result.error);
      expect(result.traces.single.resultJson['distance_m'], 50);
      expect(round, 2);
    });
  }
  test('cancel interrupts the active request without accepting a late answer', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final client = SurveyAiClient(config: AiProviderConfig(baseUrl: 'http://127.0.0.1:${server.port}'));
    final request = server.first;
    final task = client.chatWithTools(prompt: 'test');
    await request;
    client.cancel();
    expect((await task.timeout(const Duration(seconds: 3))).error, 'Cancelled');
  });
}
