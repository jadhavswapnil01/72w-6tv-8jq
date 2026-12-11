import 'dart:convert';

import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tourist_safety/features/ai/models/hf_search_service.dart';

void main() {
  group('guessModelType', () {
    test('families by name, most specific first', () {
      expect(guessModelType('unsloth/gemma-4-E2B-it-GGUF'), ModelType.gemma4);
      expect(guessModelType('google/functiongemma-270m-it'), ModelType.functionGemma);
      expect(guessModelType('bartowski/gemma-3-1b-it-GGUF'), ModelType.gemmaIt);
      expect(guessModelType('unsloth/gemma-3n-E2B-it-GGUF'), ModelType.gemmaIt);
      expect(guessModelType('unsloth/DeepSeek-R1-Distill-Qwen-1.5B-GGUF'), ModelType.deepSeek);
      expect(guessModelType('Qwen3-0.6B-Q4_K_M.gguf'), ModelType.qwen3);
      expect(guessModelType('unsloth/Qwen3.5-4B-GGUF'), ModelType.qwen35);
      expect(guessModelType('unsloth/Qwen3.8-27B-GGUF'), ModelType.qwen35);
      expect(guessModelType('Qwen/Qwen2.5-0.5B-Instruct-GGUF'), ModelType.qwen);
      expect(guessModelType('TheBloke/TinyLlama-1.1B-Chat-v1.0-GGUF'), ModelType.llama);
      expect(guessModelType('MaziyarPanahi/Hammer2.1-0.5b-GGUF'), ModelType.hammer);
      expect(guessModelType('microsoft/Phi-4-mini-instruct-gguf'), ModelType.phi);
      expect(guessModelType('HuggingFaceTB/SmolLM3-3B-GGUF'), ModelType.general);
    });
  });

  group('HfSearchService', () {
    late List<Uri> requests;
    late Map<String, String?> auth;

    HfSearchService service(Map<String, Object> responses, {String? token}) => HfSearchService(
          token: token,
          client: MockClient((request) async {
            requests.add(request.url);
            auth[request.url.path] = request.headers['Authorization'];
            final body = responses[request.url.path];
            return body == null ? http.Response('not found', 404) : http.Response(jsonEncode(body), 200);
          }),
        );

    setUp(() {
      requests = [];
      auth = {};
    });

    test('search asks for GGUF repos by downloads and reads gating', () async {
      final repos = await service({
        '/api/models': [
          {'id': 'unsloth/Qwen3-0.6B-GGUF', 'downloads': 900, 'likes': 12, 'gated': false, 'tags': ['gguf', 'qwen3']},
          {'id': 'google/gemma-3-1b-it-qat-q4_0-gguf', 'downloads': 500, 'likes': 3, 'gated': 'manual', 'tags': ['gguf']},
        ],
      }).search('  qwen ');
      final q = requests.single.queryParameters;
      expect(requests.single.host, 'huggingface.co');
      expect(q, {'search': 'qwen', 'filter': 'gguf', 'sort': 'downloads', 'limit': '30'});
      expect(repos.map((r) => r.id), ['unsloth/Qwen3-0.6B-GGUF', 'google/gemma-3-1b-it-qat-q4_0-gguf']);
      expect(repos.first.gated, isFalse);
      expect(repos.last.gated, isTrue);
      expect(repos.first.downloads, 900);
    });

    test('search leaves out repos tagged for a task that is not chat', () async {
      final repos = await service({
        '/api/models': [
          {'id': 'x/Qwen3-ASR-0.6B-gguf', 'pipeline_tag': 'automatic-speech-recognition'},
          {'id': 'x/embed-gguf', 'pipeline_tag': 'feature-extraction'},
          {'id': 'x/chat-gguf', 'pipeline_tag': 'text-generation'},
          {'id': 'x/vlm-gguf', 'pipeline_tag': 'image-text-to-text'},
          {'id': 'x/untagged-gguf'},
          // Qwen/Qwen3-Embedding-0.6B-GGUF: no pipeline tag, the task only in the tags.
          {'id': 'x/Qwen3-Embedding-0.6B-GGUF', 'tags': ['gguf', 'feature-extraction']},
          {'id': 'x/reranker-gguf', 'tags': ['gguf', 'text-ranking']},
        ],
      }).search('qwen');
      expect(repos.map((r) => r.id), ['x/chat-gguf', 'x/vlm-gguf', 'x/untagged-gguf']);
    });

    test('an empty query sends nothing', () async {
      expect(await service({}).search('   '), isEmpty);
      expect(requests, isEmpty);
    });

    test('ggufFiles lists single-file models with their hash, pinned to the commit', () async {
      final files = await service({
        '/api/models/unsloth/Qwen3-0.6B-GGUF': {
          'sha': '50968a4468ef4233ed78cd7c3de230dd1d61a56b',
          'gated': false,
          'siblings': [
            {'rfilename': 'README.md', 'size': 10},
            {'rfilename': 'Qwen3-0.6B-Q4_K_M.gguf', 'size': 396705472, 'lfs': {'sha256': 'AC2D', 'size': 396705472}},
            {'rfilename': 'Qwen3-0.6B-Q2_K.gguf', 'size': 296238784, 'lfs': {'sha256': '26d0', 'size': 296238784}},
            {'rfilename': 'mmproj-F16.gguf', 'size': 100, 'lfs': {'sha256': 'ee', 'size': 100}},
            {'rfilename': 'BF16/Qwen3-0.6B-BF16-00001-of-00002.gguf', 'size': 5, 'lfs': {'sha256': 'ff', 'size': 5}},
          ],
        },
      }).ggufFiles('unsloth/Qwen3-0.6B-GGUF');
      expect(requests.single.queryParameters, {'blobs': 'true'});
      expect(files.map((f) => f.path), ['Qwen3-0.6B-Q2_K.gguf', 'Qwen3-0.6B-Q4_K_M.gguf']);
      final q4 = files.last;
      expect(q4.sha256, 'ac2d');
      expect(q4.sizeBytes, 396705472);
      expect(q4.revision, '50968a4468ef4233ed78cd7c3de230dd1d61a56b');

      final entry = q4.toEntry();
      expect(entry.fileType, ModelFileType.gguf);
      expect(entry.modelType, ModelType.qwen3);
      expect(entry.variantId, 'unsloth/Qwen3-0.6B-GGUF/Qwen3-0.6B-Q4_K_M.gguf');
      expect(entry.url,
          'https://huggingface.co/unsloth/Qwen3-0.6B-GGUF/resolve/50968a4468ef4233ed78cd7c3de230dd1d61a56b/Qwen3-0.6B-Q4_K_M.gguf');
      expect(entry.installFilename, 'unsloth--Qwen3-0.6B-GGUF--Qwen3-0.6B-Q4_K_M.gguf');
      expect(entry.gated, isFalse);
    });

    test('the token goes only to gated repos', () async {
      final responses = <String, Object>{
        '/api/models/open/model-GGUF': {'sha': 'a' * 40, 'gated': false, 'siblings': []},
        '/api/models/closed/model-GGUF': {'sha': 'b' * 40, 'gated': 'auto', 'siblings': []},
      };
      final s = service(responses, token: 'hf_x');
      await s.ggufFiles('open/model-GGUF');
      await s.ggufFiles('closed/model-GGUF', gated: true);
      expect(auth['/api/models/open/model-GGUF'], isNull);
      expect(auth['/api/models/closed/model-GGUF'], 'Bearer hf_x');
    });

    test('a failed request reads as an error the UI can show', () async {
      await expectLater(service({}).ggufFiles('gone/repo'), throwsA(isA<HfSearchException>()));
    });
  });
}
